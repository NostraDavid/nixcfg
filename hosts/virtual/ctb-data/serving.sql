-- Version 1 of the rebuildable projection. Apply as postgres to ctb_serving.
BEGIN;
CREATE EXTENSION IF NOT EXISTS timescaledb;
REVOKE ALL ON DATABASE ctb_serving FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE ctb_serving TO ctb_projection;
GRANT CONNECT ON DATABASE ctb_serving TO ctb_reader;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

CREATE SCHEMA IF NOT EXISTS ctb_serving;
REVOKE ALL ON SCHEMA ctb_serving FROM PUBLIC;
GRANT USAGE ON SCHEMA ctb_serving TO ctb_projection, ctb_reader;

CREATE TABLE IF NOT EXISTS ctb_serving.artifacts (
    artifact_key bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    artifact_id text NOT NULL CHECK (artifact_id ~ '^[0-9a-f]{64}$'),
    manifest_path text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ctb_serving.candles (
    market text NOT NULL CHECK (market ~ '^[A-Z0-9]+-[A-Z0-9]+$'),
    candle_interval text NOT NULL CHECK (candle_interval IN ('1m', '1d')),
    candle_start timestamptz NOT NULL,
    open numeric(38,18),
    high numeric(38,18),
    low numeric(38,18),
    close numeric(38,18),
    volume numeric(38,18),
    observed_candles smallint,
    missing_minutes smallint,
    reason text CHECK (reason IN ('no_candle', 'no_valid_version')),
    quality text CHECK (quality IN ('valid', 'degraded')),
    freshness text CHECK (freshness IN ('current', 'stale')),
    rejected_versions integer NOT NULL CHECK (rejected_versions >= 0),
    details jsonb CHECK (jsonb_typeof(details) = 'object'),
    artifact_key bigint REFERENCES ctb_serving.artifacts,
    PRIMARY KEY (market, candle_interval, candle_start),
    CHECK (candle_start >= TIMESTAMPTZ '1970-01-01 00:00:00+00'),
    CHECK (candle_start = date_bin(
        CASE candle_interval WHEN '1d' THEN INTERVAL '1 day' ELSE INTERVAL '1 minute' END,
        candle_start, TIMESTAMPTZ '1970-01-01 00:00:00+00')),
    CHECK (
        (reason IS NOT DISTINCT FROM 'no_valid_version' AND artifact_key IS NULL
            AND quality IS NULL AND freshness IS NULL AND rejected_versions > 0)
        OR
        (reason IS DISTINCT FROM 'no_valid_version' AND artifact_key IS NOT NULL
            AND quality IS NOT NULL AND freshness IS NOT NULL)
    ),
    CHECK (
        (num_nonnulls(open, high, low, close, volume) = 5 AND reason IS NULL)
        OR
        (num_nonnulls(open, high, low, close, volume) = 0 AND
            (reason IS NOT NULL OR (candle_interval = '1d' AND observed_candles = 0)))
    ),
    CHECK (
        (candle_interval = '1m' OR reason IS NOT DISTINCT FROM 'no_valid_version')
        AND observed_candles IS NULL AND missing_minutes IS NULL
        OR
        (candle_interval = '1d' AND reason IS NULL AND observed_candles IS NOT NULL
            AND missing_minutes IS NOT NULL AND observed_candles >= 0 AND missing_minutes >= 0
            AND observed_candles + missing_minutes = 1440)
    )
);
SELECT public.create_hypertable(
    'ctb_serving.candles', 'candle_start', chunk_time_interval => INTERVAL '7 days',
    create_default_indexes => false, if_not_exists => true
);

CREATE TABLE IF NOT EXISTS ctb_serving.coverage (
    market text NOT NULL CHECK (market ~ '^[A-Z0-9]+-[A-Z0-9]+$'),
    candle_interval text NOT NULL CHECK (candle_interval IN ('1m', '1d')),
    covered_from timestamptz NOT NULL,
    covered_through timestamptz NOT NULL,
    PRIMARY KEY (market, candle_interval),
    CHECK (covered_from < covered_through)
);

GRANT SELECT, INSERT ON ctb_serving.artifacts TO ctb_projection;
GRANT SELECT, INSERT, UPDATE, DELETE ON ctb_serving.candles TO ctb_projection;
GRANT SELECT, INSERT, UPDATE ON ctb_serving.coverage TO ctb_projection;
GRANT SELECT ON ctb_serving.artifacts, ctb_serving.candles, ctb_serving.coverage TO ctb_reader;
COMMIT;
