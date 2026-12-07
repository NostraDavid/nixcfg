"""Replay the verified public NFS export into the private CTB read database."""

import argparse
import csv
import datetime as dt
import fcntl
import io
import json
import subprocess
from pathlib import Path

from ctb_bitvavo.minute_candles import MinuteCandleQuery, read_minute_candles
from ctb_bitvavo.normalized import VALUE_COLUMNS
from ctb_bitvavo.query import DailyCandleQuery, SelectedDay, read_daily_candles

MINUTE = dt.timedelta(minutes=1)
DAY = dt.timedelta(days=1)
INTERVALS = {"1m": (MINUTE, "minute-candles"), "1d": (DAY, "daily-candles")}
MARKETS = ("BTC-EUR", "ADA-EUR")

STAGE = """
BEGIN;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL statement_timeout = '45s';
SET LOCAL lock_timeout = '3s';
SELECT pg_advisory_xact_lock(8565311701) AS locked \\gset
CREATE TEMP TABLE stage (
    candle_start timestamptz PRIMARY KEY,
    open numeric(38,18), high numeric(38,18), low numeric(38,18),
    close numeric(38,18), volume numeric(38,18),
    observed_candles smallint, missing_minutes smallint,
    reason text, quality text, freshness text, rejected_versions int, details jsonb,
    artifact_id text, manifest_path text
) ON COMMIT DROP;
COPY stage FROM STDIN WITH (FORMAT csv);
"""

MERGE = """
INSERT INTO ctb_serving.artifacts (artifact_id, manifest_path)
SELECT DISTINCT artifact_id, manifest_path FROM stage WHERE artifact_id IS NOT NULL
ON CONFLICT (manifest_path) DO NOTHING;

DELETE FROM ctb_serving.candles AS old
WHERE market = :'market' AND candle_interval = :'interval'
    AND candle_start >= :'start'::timestamptz AND candle_start < :'end'::timestamptz
    AND NOT EXISTS (SELECT FROM stage WHERE stage.candle_start = old.candle_start);

INSERT INTO ctb_serving.candles AS old (
    market, candle_interval, candle_start, open, high, low, close, volume,
    observed_candles, missing_minutes, reason, quality, freshness, rejected_versions,
    details, artifact_key
)
SELECT :'market', :'interval', s.candle_start, s.open, s.high, s.low, s.close, s.volume,
    s.observed_candles, s.missing_minutes, s.reason, s.quality, s.freshness,
    s.rejected_versions, s.details, a.artifact_key
FROM stage s LEFT JOIN ctb_serving.artifacts a USING (manifest_path, artifact_id)
ON CONFLICT (market, candle_interval, candle_start) DO UPDATE SET
    (open, high, low, close, volume, observed_candles, missing_minutes,
        reason, quality, freshness, rejected_versions, details, artifact_key) =
    (excluded.open, excluded.high, excluded.low, excluded.close, excluded.volume,
        excluded.observed_candles, excluded.missing_minutes, excluded.reason,
        excluded.quality, excluded.freshness, excluded.rejected_versions,
        excluded.details, excluded.artifact_key)
WHERE old IS DISTINCT FROM excluded;

-- A zero-row RETURNING is a psql error: roll back instead of hiding a gap.
INSERT INTO ctb_serving.coverage AS old VALUES (:'market', :'interval', :'start', :'end')
ON CONFLICT (market, candle_interval) DO UPDATE SET
    covered_from = LEAST(old.covered_from, excluded.covered_from),
    covered_through = GREATEST(old.covered_through, excluded.covered_through)
WHERE old.covered_from <= excluded.covered_through
    AND excluded.covered_from <= old.covered_through
RETURNING 1 AS advanced \\gset
COMMIT;
"""


def midnight(day: dt.date) -> dt.datetime:
    return dt.datetime.combine(day, dt.time(), dt.UTC)


def read_window(
    root: Path, market: str, interval: str, start: dt.datetime, end: dt.datetime
) -> list[tuple]:
    if interval == "1m":
        page = read_minute_candles(
            root, MinuteCandleQuery(market=market, start=start, end=end)
        )
        if not page.lookup_complete or page.pagination.next_offset is not None:
            raise ValueError(
                f"Incomplete source lookup for {market} {start} through {end}"
            )
        values = {row["candle_start"]: row for row in page.data.iter_rows(named=True)}
        return [
            (
                item.candle_start,
                *(values.get(item.candle_start, {}).get(col) for col in VALUE_COLUMNS),
                None,
                None,
                item.reason,
                item.quality,
                item.freshness,
                item.rejected_versions,
                None,
                item.artifact_id,
                item.manifest_path,
            )
            for item in page.minutes
            if item.reason != "missing"
        ]
    page = read_daily_candles(
        root, DailyCandleQuery(markets=[market], start=start.date(), end=end.date())
    )
    if page.pagination.next_offset is not None:
        raise ValueError("Unexpected pagination during daily replay")
    values = {row["day_start"]: row for row in page.data.iter_rows(named=True)}
    rows = []
    for day in page.days:
        if not isinstance(day, SelectedDay) and day.reason == "missing":
            continue
        stamp = midnight(day.day)
        record = values.get(stamp, {})
        details = day.model_dump(
            mode="json", include={"quality_warnings", "rejected_candidates"}
        )
        details = {key: value for key, value in details.items() if value}
        rows.append(
            (
                stamp,
                *(record.get(col) for col in VALUE_COLUMNS),
                record.get("observed_candles"),
                record.get("missing_minutes"),
                None if isinstance(day, SelectedDay) else day.reason,
                record.get("quality"),
                record.get("freshness"),
                len(day.rejected_candidates),
                json.dumps(details) if details else None,
                day.artifact_id if isinstance(day, SelectedDay) else None,
                day.manifest_path if isinstance(day, SelectedDay) else None,
            )
        )
    return rows


def psql(dsn: str, sql: str, **variables: str) -> str:
    # The service pins PATH and the local peer DSN. psql quotes bound SQL literals.
    return subprocess.run(  # noqa: S603
        [  # noqa: S607
            "psql",
            "-XwqAt",
            "--set=ON_ERROR_STOP=1",
            "--dbname",
            dsn,
            *[f"--set={key}={value}" for key, value in variables.items()],
        ],
        input=sql,
        text=True,
        stdout=subprocess.PIPE,
        check=True,
        timeout=60,
    ).stdout


def apply(
    dsn: str,
    market: str,
    interval: str,
    window: tuple[dt.datetime, dt.datetime],
    rows: list[tuple],
) -> None:
    start, end = window
    staged = io.StringIO(newline="")
    csv.writer(staged, lineterminator="\n").writerows(rows)
    psql(
        dsn,
        STAGE + staged.getvalue() + "\\.\n" + MERGE,
        market=market,
        interval=interval,
        start=start.isoformat(),
        end=end.isoformat(),
    )


def first_day(root: Path, market: str, dataset: str) -> dt.datetime:
    path = root / "var/data/curated/bitvavo/public" / dataset / market
    return midnight(
        min(
            dt.date.fromisoformat(item.name)
            for item in path.iterdir()
            if not item.name.startswith(".") and item.is_dir()
        )
    )


def bounds(receipt: Path) -> dict[str, dt.datetime]:
    with receipt.open("rb") as file:
        state = json.loads(file.read(16 * 1024))
    if state["markets"] != list(MARKETS):
        raise ValueError(
            "The projection is limited to the admitted publication markets"
        )
    minute = dt.datetime.fromisoformat(state["minute_through"])
    now = dt.datetime.now(dt.UTC)
    day = dt.date.fromisoformat(state["daily_through"])
    if (
        minute.utcoffset() != dt.timedelta(0)
        or minute.second
        or minute.microsecond
        or minute > now
        or day > now.date()
    ):
        raise ValueError("Invalid closed UTC publication watermarks")
    return {"1m": minute, "1d": midnight(day)}


def project(
    dsn: str, root: Path, publication: Path, replay_from: dt.date | None
) -> None:
    watermarks = bounds(publication)
    raw = psql(
        dsn,
        """SELECT coalesce(json_agg(c), '[]'::json) FROM ctb_serving.coverage c;""",
    )
    covered = {
        (row["market"], row["candle_interval"]): (
            dt.datetime.fromisoformat(row["covered_from"]).astimezone(dt.UTC),
            dt.datetime.fromisoformat(row["covered_through"]).astimezone(dt.UTC),
        )
        for row in json.loads(raw)
    }
    for interval, (step, dataset) in INTERVALS.items():
        # A normal timer run is bounded; a repeat resumes from the committed range.
        width = 720 * step if interval == "1m" else 14 * step
        overlap = 10 * step if interval == "1m" else step
        end = watermarks[interval]
        for market in MARKETS:
            old = covered.get((market, interval))
            if old and old[1] > end:
                raise ValueError(
                    "Publication watermark regressed; investigate before replay"
                )
            first = old[0] if old else first_day(root, market, dataset)
            if replay_from is not None:
                start = max(first, midnight(replay_from))
            elif old:
                if old[1] == end:
                    continue
                start = max(first, old[1] - overlap)
            else:
                start = first
            if start >= end:
                continue
            while start < end:
                stop = min(end, start + width)
                rows = read_window(root, market, interval, start, stop)
                apply(dsn, market, interval, (start, stop), rows)
                print(
                    f"{market} {interval} [{start}, {stop}): {len(rows)} positions",
                    flush=True,
                )
                start = stop
                if replay_from is None:
                    break


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, required=True)
    parser.add_argument("--publication", type=Path, required=True)
    parser.add_argument(
        "--lock-file", type=Path, default=Path("/run/ctb-projection/project.lock")
    )
    parser.add_argument("--dsn", default="dbname=ctb_serving user=ctb_projection")
    parser.add_argument("--replay-from", type=dt.date.fromisoformat)
    args = parser.parse_args()
    with args.lock_file.open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        project(args.dsn, args.project_root, args.publication, args.replay_from)
