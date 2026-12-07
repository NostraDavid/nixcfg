#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: test-serving.sh [--pg-bin DIR] [--markets N] [--days N] [--minutes-per-day N]

Run as an unprivileged user with PostgreSQL (including TimescaleDB) in DIR
or on PATH, plus jq. Uses private Unix sockets and deletes all generated data
on exit. Set TMPDIR to choose a filesystem with enough scratch space.

Defaults: 200 markets, 42 days, 120 minute candles per market per day
(1,008,000 minute candles plus daily candles). Minimum: 1 market, 21 days,
1 minute per day. Maximum: 1,000,000 days, 1440 minutes per day.
Quick smoke: --markets 2 --days 21 --minutes-per-day 3

Compares one bulk COPY and warmed query plans on a synthetic, intermittent
workload. This is not a multi-year, full-density acceptance test.
EOF
}

die() {
    printf '%s\n' "$*" >&2
    exit 1
}

pg_bin=
markets=200
days=42
minutes=120
while (($#)); do
    case $1 in
    -h | --help)
        usage
        exit 0
        ;;
    --pg-bin | --markets | --days | --minutes-per-day)
        (($# >= 2)) || die "$1 needs a value"
        case $1 in
        --pg-bin) pg_bin=$2 ;;
        --markets) markets=$2 ;;
        --days) days=$2 ;;
        --minutes-per-day) minutes=$2 ;;
        esac
        shift 2
        ;;
    *) die "Unknown option: $1 (see --help)" ;;
    esac
done
for value in "$markets" "$days" "$minutes"; do
    [[ $value =~ ^[1-9][0-9]{0,8}$ ]] || die 'Volume arguments must be positive integers of at most nine digits'
done
((days >= 21 && days <= 1000000 && minutes <= 1440)) ||
    die 'Require 21–1000000 days and no more than 1440 minutes per day'
((EUID != 0)) || die 'Run as an unprivileged user; initdb refuses root'
if [[ -n $pg_bin ]]; then
    pg_bin=$(cd -- "$pg_bin" && pwd -P)
    PATH=$pg_bin:$PATH
fi
for utility in initdb pg_ctl psql pg_dump pg_restore; do
    if [[ -n $pg_bin ]]; then
        [[ -x $pg_bin/$utility ]] || die "Missing $utility in $pg_bin"
    else
        command -v "$utility" >/dev/null || die "Missing $utility (use --pg-bin or set PATH)"
    fi
done
command -v jq >/dev/null || die 'Missing jq'

schema=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/serving.sql
[[ -r $schema ]] || die "Cannot read $schema"

# Ignore inherited connection settings, including PGHOSTADDR and PGSERVICE.
while IFS= read -r setting; do
    unset "$setting"
done < <(compgen -e PG)
umask 077
scratch_parent=${TMPDIR:-/tmp}
if [[ -z ${TMPDIR:-} && -w /tmp/opencode ]]; then
    scratch_parent=/tmp/opencode
fi
scratch_parent=$(cd -- "$scratch_parent" && pwd -P)
scratch=$(mktemp -d "$scratch_parent/ctb-serving.XXXXXXXX")
export PGPASSFILE=$scratch/no-password-file

cleanup() {
    local status=$? cluster stop_failed=0
    for cluster in plain source restored; do
        if [[ -f $scratch/$cluster/postmaster.pid ]]; then
            pg_ctl -D "$scratch/$cluster" -m fast -w stop >/dev/null || stop_failed=1
        fi
    done
    if ((stop_failed)); then
        printf 'Could not stop a test cluster; data retained at %s\n' "$scratch" >&2
        exit 1
    fi
    rm -rf -- "$scratch"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cp -- "$schema" "$scratch/serving.sql"
schema=$scratch/serving.sql

start_cluster() {
    local cluster=$1 preload=$2
    initdb -D "$scratch/$cluster" -U postgres --locale=C --encoding=UTF8 \
        --auth-local=trust --auth-host=reject --data-checksums >/dev/null
    cat >>"$scratch/$cluster/postgresql.conf" <<EOF
listen_addresses = ''
port = 5432
unix_socket_directories = '.'
unix_socket_permissions = 0700
timezone = 'UTC'
shared_preload_libraries = '$preload'
EOF
    if [[ $preload == timescaledb ]]; then
        echo "timescaledb.telemetry_level = 'off'" >>"$scratch/$cluster/postgresql.conf"
    fi
    if ! pg_ctl -D "$scratch/$cluster" -l "$scratch/$cluster.log" -w start >/dev/null; then
        cat "$scratch/$cluster.log" >&2
        die "Could not start $cluster cluster"
    fi
}

sql() {
    local cluster=$1
    shift
    PGHOST=$scratch/$cluster PGPORT=5432 PGUSER=postgres psql -X -w -v ON_ERROR_STOP=1 "$@"
}

create_database() {
    sql "$1" -q -d postgres <<'SQL'
CREATE ROLE ctb_projection LOGIN;
CREATE ROLE ctb_reader LOGIN;
CREATE DATABASE ctb_serving;
SQL
}

bulk_load() {
    local cluster=$1
    printf '\n%s bulk load (server COPY plus local transfer and commit):\n' "$cluster"
    sql "$cluster" -U ctb_projection -d ctb_serving -q <<'SQL'
INSERT INTO ctb_serving.artifacts (artifact_id, manifest_path)
VALUES (repeat('1', 64), 'synthetic/manifest.json');
SQL
    sql "$cluster" -U ctb_projection -d ctb_serving -c '\timing on' \
        -c 'COPY ctb_serving.candles FROM STDIN WITH (FORMAT csv)' <"$scratch/candles.csv"
    sql "$cluster" -U ctb_projection -d ctb_serving -q -v days="$days" <<'SQL'
INSERT INTO ctb_serving.coverage
SELECT DISTINCT market, candle_interval, TIMESTAMPTZ '2020-01-01',
       TIMESTAMPTZ '2020-01-01' + make_interval(days => :days)
FROM ctb_serving.candles;
SQL
    sql "$cluster" -q -d ctb_serving -c 'ANALYZE ctb_serving.candles'
}

query_plan() {
    local cluster=$1 label=$2 start=$3 end=$4 statement
    statement="EXPLAIN (ANALYZE, VERBOSE, BUFFERS, FORMAT JSON)
SELECT candle_start, open, high, low, close, volume, reason
FROM ctb_serving.candles
WHERE market = 'M1-USD' AND candle_interval = '1m'
  AND candle_start >= TIMESTAMPTZ '$start'
  AND candle_start < $end
ORDER BY candle_start"
    sql "$cluster" -U ctb_reader -d ctb_serving -Atc "$statement" >/dev/null
    printf '%s %s (one warm server execution; no result transfer):\n' "$cluster" "$label"
    sql "$cluster" -U ctb_reader -d ctb_serving -Atc "$statement" | jq '.[0] | {
		planning_ms: ."Planning Time", execution_ms: ."Execution Time",
		rows: .Plan."Actual Rows", shared_hit_blocks: .Plan."Shared Hit Blocks",
		shared_read_blocks: .Plan."Shared Read Blocks",
		chunks_scanned: ([.Plan | .. | objects |
			select(.Schema == "_timescaledb_internal" and ."Actual Loops" > 0) |
			."Relation Name"] | unique | length)
	}' | tee "$scratch/$cluster-$label.json"
}

contents() {
    local cluster=$1 table
    for table in artifacts candles coverage; do
        # Compare the full, key-ordered contents without retaining a second row file.
        sql "$cluster" -d ctb_serving -qc \
            "COPY (SELECT * FROM ctb_serving.$table ORDER BY 1, 2, 3) TO STDOUT WITH (FORMAT csv)" |
            sha256sum
    done
    sql "$cluster" -d ctb_serving -Atc 'SELECT last_value, is_called FROM ctb_serving.artifacts_artifact_key_seq'
}

schema_dump() {
    PGHOST=$scratch/$1 PGPORT=5432 PGUSER=postgres pg_dump -w -s -n ctb_serving -d ctb_serving |
        sed -E '/^\\(un)?restrict /d'
    sql "$1" -d ctb_serving -At <<'SQL'
SELECT extversion FROM pg_extension WHERE extname = 'timescaledb';
SELECT dimension_number, column_name, column_type, time_interval
FROM timescaledb_information.dimensions
WHERE hypertable_schema = 'ctb_serving' AND hypertable_name = 'candles'
ORDER BY dimension_number;
SELECT range_start, range_end, is_compressed
FROM timescaledb_information.chunks
WHERE hypertable_schema = 'ctb_serving' AND hypertable_name = 'candles'
ORDER BY range_start;
SHOW timescaledb.restoring;
SELECT datacl FROM pg_database WHERE datname = current_database();
SELECT rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls
FROM pg_roles WHERE rolname IN ('ctb_projection', 'ctb_reader') ORDER BY rolname;
SQL
}

check_reader() {
    sql "$1" -U ctb_reader -d ctb_serving -q <<'SQL'
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM ctb_serving.candles)
        OR NOT EXISTS (SELECT FROM ctb_serving.artifacts)
        OR NOT EXISTS (SELECT FROM ctb_serving.coverage) THEN
        RAISE EXCEPTION 'Reader could not see synthetic contents';
    END IF;
    IF has_database_privilege(current_database(), 'CREATE,TEMP')
        OR has_schema_privilege('ctb_serving', 'CREATE')
        OR has_schema_privilege('public', 'CREATE')
        OR has_sequence_privilege('ctb_serving.artifacts_artifact_key_seq', 'USAGE,UPDATE')
        OR EXISTS (
            SELECT FROM pg_tables WHERE schemaname = 'ctb_serving'
            AND has_table_privilege(format('%I.%I', schemaname, tablename),
                                    'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
        ) THEN
        RAISE EXCEPTION 'Reader has unexpected write privileges';
    END IF;
    BEGIN
        UPDATE ctb_serving.candles SET close = 1 WHERE false;
        RAISE EXCEPTION 'Reader UPDATE unexpectedly succeeded';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;
END
$$;
SQL
}

printf '%s\n' "$(psql --version)"
printf 'Synthetic workload: %s markets, %s days, %s minute candles and %s daily candles\n' \
    "$markets" "$days" "$((markets * days * minutes))" "$((markets * days))"

start_cluster plain ''
create_database plain
# Use the serving DDL verbatim except for the extension and hypertable conversion.
sed -e '/^CREATE EXTENSION IF NOT EXISTS timescaledb;$/d' \
    -e '/^SELECT public\.create_hypertable(/,/^);$/d' "$schema" |
    sql plain -q -d ctb_serving
sql plain -q -d ctb_serving -v markets="$markets" -v days="$days" -v minutes="$minutes" \
    >"$scratch/candles.csv" <<'SQL'
COPY (
    WITH samples AS (
        SELECT market, day, minute,
               (market + minute)::numeric + 0.123456789012345678 AS price,
               minute IN (13, 17) AS gap
        FROM generate_series(0, :days - 1) AS day
        CROSS JOIN generate_series(1, :markets) AS market
        CROSS JOIN generate_series(-1, :minutes - 1) AS minute
    )
    SELECT 'M' || market || '-USD',
           CASE WHEN minute = -1 THEN '1d' ELSE '1m' END,
           TIMESTAMPTZ '2020-01-01' + make_interval(days => day, mins => greatest(minute, 0)),
           CASE WHEN NOT gap THEN price END,
           CASE WHEN NOT gap THEN price + 1 END,
           CASE WHEN NOT gap THEN price - 1 END,
           CASE WHEN NOT gap THEN price + 0.000000000000000001 END,
           CASE WHEN NOT gap THEN 42.000000000000000001 END,
           CASE WHEN minute = -1 THEN :minutes - (:minutes > 13)::int - (:minutes > 17)::int END,
           CASE WHEN minute = -1 THEN 1440 - :minutes + (:minutes > 13)::int + (:minutes > 17)::int END,
           CASE minute WHEN 13 THEN 'no_candle' WHEN 17 THEN 'no_valid_version' END,
           CASE WHEN minute <> 17 THEN 'valid' END,
           CASE WHEN minute <> 17 THEN 'current' END,
           (minute = 17)::int,
           CASE WHEN gap THEN jsonb_build_object('synthetic_gap', true) END,
           CASE WHEN minute <> 17 THEN 1 END
    FROM samples
    ORDER BY day, minute, market
) TO STDOUT WITH (FORMAT csv);
SQL
bulk_load plain
printf 'plain table + indexes + TOAST bytes: '
sql plain -d ctb_serving -Atc "SELECT pg_total_relation_size('ctb_serving.candles')"
query_plan plain bounded 2020-01-02 "TIMESTAMPTZ '2020-01-03'"
query_plan plain long 2020-01-01 "TIMESTAMPTZ '2020-01-01' + INTERVAL '$days days'"
contents plain >"$scratch/plain.contents"
pg_ctl -D "$scratch/plain" -m fast -w stop >/dev/null

start_cluster source timescaledb
create_database source
sql source -q -d ctb_serving -f "$schema"
sql source -q -d ctb_serving -f "$schema"
bulk_load source
printf 'TimescaleDB version, candles table + chunks + indexes + TOAST bytes, chunks:\n'
sql source -d ctb_serving -c "
SELECT extversion, hypertable_size('ctb_serving.candles') AS bytes,
       (SELECT count(*) FROM show_chunks('ctb_serving.candles')) AS chunks
FROM pg_extension WHERE extname = 'timescaledb'"
query_plan source bounded 2020-01-02 "TIMESTAMPTZ '2020-01-03'"
query_plan source long 2020-01-01 "TIMESTAMPTZ '2020-01-01' + INTERVAL '$days days'"
chunks=$(sql source -d ctb_serving -Atc "SELECT count(*) FROM show_chunks('ctb_serving.candles')")
jq -e --argjson chunks "$chunks" '.chunks_scanned > 0 and .chunks_scanned < $chunks' \
    "$scratch/source-bounded.json" >/dev/null || die 'Bounded query did not demonstrate chunk pruning'
contents source >"$scratch/source.contents"
diff -u "$scratch/plain.contents" "$scratch/source.contents"
schema_dump source >"$scratch/source.schema"
check_reader source

printf '\nRestoring a custom-format logical dump into a fresh TimescaleDB cluster...\n'
PGHOST=$scratch/source PGPORT=5432 PGUSER=postgres pg_dump -w -Fc \
    -d ctb_serving -f "$scratch/serving.dump"
start_cluster restored timescaledb
create_database restored
# A database-only restore into an existing database needs its global roles and
# database-level ACL recreated. The archive restores schema/object ownership and grants.
sql restored -q -d ctb_serving <<'SQL'
REVOKE ALL ON DATABASE ctb_serving FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE ctb_serving TO ctb_projection;
GRANT CONNECT ON DATABASE ctb_serving TO ctb_reader;
CREATE EXTENSION timescaledb;
SELECT timescaledb_pre_restore();
SQL
PGHOST=$scratch/restored PGPORT=5432 PGUSER=postgres pg_restore -w --exit-on-error \
    -d ctb_serving "$scratch/serving.dump"
sql restored -q -d ctb_serving -c 'SELECT timescaledb_post_restore()'
contents restored >"$scratch/restored.contents"
diff -u "$scratch/source.contents" "$scratch/restored.contents"
schema_dump restored >"$scratch/restored.schema"
diff -u "$scratch/source.schema" "$scratch/restored.schema"
check_reader restored
printf 'PASS: plain/source/restore row contents match; restored schema, role grants and reader access verified.\n'
