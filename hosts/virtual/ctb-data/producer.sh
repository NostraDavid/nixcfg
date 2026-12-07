#!/usr/bin/env bash
set -euo pipefail
export PATH=/nix/var/nix/profiles/ctb-toolchain/bin:/run/current-system/sw/bin
export CTB_PROJECT_ROOT=/srv/ctb-data/producer
export DAGSTER_HOME=$CTB_PROJECT_ROOT/var/dagster
export DAGSTER_DISABLE_TELEMETRY=1 CTB_TRACE_EXPORT=0 OTEL_SDK_DISABLED=true
export PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1
unset PYTHONHOME PYTHONPATH VIRTUAL_ENV
umask 077

fail() {
    printf 'ctb-producer: %s\n' "$*" >&2
    exit 1
}

read -r release </etc/ctb/producer/revision || fail 'producer release pin is missing'
[[ $release =~ ^[0-9a-f]{40}$ ]] || fail 'producer release pin is invalid'
bin=/opt/ctb/releases/$release/dagster-runtime/.venv/bin
uid=$(id -u ctb-producer)
[[ $(id -u) == "$uid" ]] || fail 'run as ctb-producer'
mount=/srv/ctb-data
device=$(findmnt -rn -o MAJ:MIN -M "$mount" -t ext4 -O noexec,nosuid,nodev) ||
    fail "$mount is not a mounted ext4 volume with noexec,nosuid,nodev"
[[ $device != "$(findmnt -rn -o MAJ:MIN -M /)" ]] || fail 'data volume is the OS filesystem'
cd "$CTB_PROJECT_ROOT"
[[ $PWD == "$(pwd -P)" ]] || fail 'project root must not be a symlink'
[[ -d dagster-runtime && ! -L dagster-runtime ]] || fail 'configuration directory missing or symlinked'
[[ ! -e .env && ! -L .env ]] || fail 'production project root must not have a .env file'
for path in "$CTB_PROJECT_ROOT" "$CTB_PROJECT_ROOT/var" "$DAGSTER_HOME"; do
    [[ -d $path && ! -L $path && $(findmnt -rn -o MAJ:MIN -T "$path") == "$device" ]] ||
        fail "$path must reside directly on $mount"
done
for path in "$CTB_PROJECT_ROOT/var" "$DAGSTER_HOME"; do
    [[ -O $path && -w $path ]] || fail "$path must be writable and owned by ctb-producer"
done
[[ -f $DAGSTER_HOME/dagster.yaml && ! -L $DAGSTER_HOME/dagster.yaml ]] ||
    fail 'Dagster instance configuration is missing or symlinked'
[[ -x $bin/python && -x $bin/dagster-daemon ]] || fail "runtime missing at $bin"

workspace='dagster-runtime/workspace.yaml'
marker=var/bootstrap-v1.ok
lock=var/.producer.lock
checks=$(dirname -- "${BASH_SOURCE[0]}")/checks.py
dagster=("$bin/python" -m dagster)
module=ctb_dagster_runtime.definitions

case ${1:-} in
run | bootstrap)
    [[ ! -L $lock && (! -e $lock || (-f $lock && -O $lock)) ]] ||
        fail 'producer lock is not an owned regular file'
    exec 9>>"$lock"
    flock -n 9 || fail 'another producer or bootstrap owns the state lock'
    ;;
ledger | recent) exec "$bin/python" "$checks" "$1" ;;
apply-operator-priority | restore-bootstrap-priority) ;;
*) fail 'usage: producer.sh {bootstrap|run|ledger|recent|apply-operator-priority|restore-bootstrap-priority}' ;;
esac

if [[ $1 == run || $1 == apply-operator-priority || $1 == restore-bootstrap-priority ]]; then
    [[ -f $marker && ! -L $marker && -O $marker && $(<"$marker") == "$release" ]] ||
        fail 'bootstrap marker missing or invalid'
    if [[ $1 != run ]]; then
        [[ $# == 1 ]] || fail "$1 accepts no arguments"
        exec "$bin/python" "$checks" "$1"
    fi
    "$bin/python" "$checks" ready
    exec setsid --wait "$bin/dagster-daemon" run -w "$workspace"
fi

[[ ! -e $marker && ! -L $marker ]] || fail 'already bootstrapped; use ledger/recent'
"$bin/python" "$checks" preflight
"${dagster[@]}" sensor stop -w "$workspace" bitvavo_candle_backfill_sensor
"${dagster[@]}" sensor stop -w "$workspace" public_data_coverage_observer_sensor
"${dagster[@]}" sensor stop -w "$workspace" public_history_status_sensor
if [[ ! -e var/ingestion/bitvavo/priority/current.json ]]; then
    "${dagster[@]}" job execute -m "$module" -a defs \
        -j bitvavo_priority_policy_job -c dagster-runtime/priority-bootstrap.yaml
fi
if ! "$bin/python" "$checks" seed_exists; then
    "${dagster[@]}" job execute -m "$module" -a defs \
        -j bitvavo_candle_backfill_plan_job -c dagster-runtime/backfill-seed.yaml
fi
"${dagster[@]}" sensor start -w "$workspace" bitvavo_candle_backfill_sensor
"$bin/python" "$checks" ready
pending=$(mktemp var/.bootstrap-v1.XXXXXX)
trap 'rm -f -- "$pending"' EXIT
printf '%s\n' "$release" >"$pending"
mv -T -- "$pending" "$marker"
