"""Verify only the producer's public scope, native ledger, and stored candles."""

import datetime as dt
import json
import os
import sys
import time
from collections import Counter
from pathlib import Path

import dagster as dg
import yaml
from ctb_bitvavo.candles import PublicRawIngestionBusy
from ctb_bitvavo.minute_candles import MinuteCandleQuery, read_minute_candles
from ctb_bitvavo.query import DailyCandleQuery, read_daily_candles
from ctb_bitvavo.storage import MAX_MANIFEST_BYTES, read_bounded
from ctb_dagster_runtime.admission import (
    PolicyRevision,
    PriorityPolicy,
    bootstrap_policy,
    configure_priority,
    current_revision,
    evaluate_admission,
)
from ctb_dagster_runtime.defs.incremental import (
    IncrementalConfig,
    eligible_end,
    load_incremental_config,
)
from ctb_dagster_runtime.intraday_planning import load_intraday_config
from ctb_dagster_runtime.planning import (
    ADMISSION_TAG,
    FINISHED,
    JOBS,
    PHASE_TAG,
    PLAN_TAG,
    SCOPE_TAG,
    BackfillConfig,
    StoredPlan,
    load_plan,
    next_requests,
    plan_identity,
)

ROOT = Path(os.environ["CTB_PROJECT_ROOT"])
DECLARED_CONFIG = Path("/etc/ctb/producer/config")
MARKETS = ["BTC-EUR", "ADA-EUR"]
OPERATOR_MARKETLESS_ENDPOINTS = frozenset(
    {"/ticker/price", "/ticker/book", "/ticker/24h"}
)
START = dt.datetime(2026, 11, 29, tzinfo=dt.UTC)
HANDOFF = dt.datetime(2026, 12, 6, tzinfo=dt.UTC)
SENSOR = "bitvavo_candle_backfill_sensor"
OTHER_SENSORS = {"public_data_coverage_observer_sensor", "public_history_status_sensor"}
PLANS = ROOT / "var/ingestion/bitvavo/backfills"
PRIORITY = ROOT / "var/ingestion/bitvavo/priority/current.json"
CONFIG = BackfillConfig(
    priority_markets=MARKETS, start=START.isoformat(), end=HANDOFF.isoformat()
).normalized()
SEED_PATH = PLANS / f"{plan_identity(CONFIG, 'backfill')}.json"


def require(condition: object, message: str) -> None:
    if not condition:
        raise SystemExit(message)


def check_config() -> IncrementalConfig:
    config_directory = ROOT / "dagster-runtime"
    for active in (
        config_directory / "backfill-seed.yaml",
        config_directory / "incremental.json",
        config_directory / "intraday.json",
        config_directory / "priority-bootstrap.yaml",
        config_directory / "priority.json",
        config_directory / "workspace.yaml",
        Path(os.environ["DAGSTER_HOME"]) / "dagster.yaml",
    ):
        declared = DECLARED_CONFIG / active.name
        message = f"Production config differs from {declared}: {active}"
        require(not active.is_symlink() and active.is_file(), message)
        actual = active.read_bytes()
        expected = declared.read_bytes()
        if active.suffix == ".json":
            require(
                json.dumps(json.loads(actual), sort_keys=True)
                == json.dumps(json.loads(expected), sort_keys=True),
                message,
            )
        else:
            require(actual == expected, message)
    for path in (
        config_directory / "trades.json",
        ROOT / "var/ingestion/bitvavo/public-history",
        ROOT / "var/ingestion/bitvavo/curated-minute-backfill",
        ROOT / "var/ingestion/bitvavo/trade-report-campaigns",
    ):
        require(
            not path.exists() and not path.is_symlink(),
            f"Unexpected state: {path.name}",
        )
    daily = load_incremental_config(ROOT)
    minute = load_intraday_config(ROOT)
    for stream in (daily, minute):
        require(
            stream is not None
            and stream.enabled
            and stream.market_mode == "explicit"
            and stream.markets == MARKETS
            and stream.start == HANDOFF
            and stream.public_request_mode == "anonymous",
            "Recurring config differs from approved explicit anonymous scope",
        )
    require(daily.settle_minutes == 5, "Daily settle window must be five minutes")
    supplied = yaml.safe_load((config_directory / "backfill-seed.yaml").read_text())
    supplied = BackfillConfig.model_validate(
        supplied["ops"]["create_candle_backfill"]["config"]
    )
    require(supplied.normalized() == CONFIG, "Seed config differs from approved scope")
    policy = json.loads((config_directory / "priority.json").read_text())
    require(
        set(policy) == {"research_markets", "reason"}
        and policy["research_markets"] == MARKETS,
        "Bootstrap policy differs from approved scope",
    )
    return daily


def check_plans(*, fresh: bool = False) -> StoredPlan | None:
    seed = None
    for path in PLANS.glob("*.json"):
        require(not path.is_symlink(), f"Symlinked plan: {path.name}")
        plan = load_plan(path)
        if (
            path == SEED_PATH
            and plan.kind == "backfill"
            and plan.config.normalized() == CONFIG
        ):
            seed = plan
            continue
        allowed_incremental = (
            not fresh
            and plan.kind == "incremental"
            and len(plan.config.priority_markets) == 1
            and plan.config.priority_markets[0] in MARKETS
            and not plan.config.additional_markets
            and not plan.config.market_starts
            and plan.config.public_request_mode == "anonymous"
        )
        require(allowed_incremental, f"Unexpected or duplicate plan: {path.name}")
        _, scope = plan.config.scopes()[0]
        require(
            scope.start >= HANDOFF
            and scope.start.time() == dt.time()
            and scope.end - scope.start == dt.timedelta(days=1)
            and len(plan.config.scopes()) == 1,
            f"Incremental range outside approved daily scope: {path.name}",
        )
    return seed


def load_operator_priority() -> PriorityPolicy | None:
    path = DECLARED_CONFIG / "operator-priority.json"
    try:
        body = read_bounded(path, MAX_MANIFEST_BYTES)
    except FileNotFoundError:
        return None
    policy = PriorityPolicy.model_validate_json(body)
    require(
        policy.campaign is None
        and set(MARKETS) <= set(policy.research_markets)
        and frozenset(policy.marketless_endpoints) == OPERATOR_MARKETLESS_ENDPOINTS,
        "Operator priority must retain BTC-EUR/ADA-EUR and grant exactly the three public ticker endpoints",
    )
    return policy


def check_admission(
    instance: dg.DagsterInstance,
    operator_policy: PriorityPolicy | None = None,
    *,
    initialized: bool = True,
) -> PolicyRevision | None:
    pinned = bootstrap_policy(ROOT)
    require(
        pinned.research_markets == MARKETS,
        "Bootstrap policy differs from approved scope",
    )
    revision = current_revision(ROOT)
    require(revision is not None or not initialized, "Missing pinned priority revision")
    policy = revision.policy if revision else pinned
    if policy == pinned:
        mode = "research_only"
    else:
        require(policy == operator_policy, "Raw admission policy is not declared")
        mode = "research_and_marketless_endpoints"
    decision = evaluate_admission(ROOT, instance)
    require(
        decision.reason == mode
        and decision.allowed_markets == frozenset(policy.research_markets)
        and decision.allowed_marketless_endpoints
        == frozenset(policy.marketless_endpoints)
        and decision.revision_id == (str(revision.revision_id) if revision else None),
        "Native Raw admission does not match the declared priority revision",
    )
    return revision


def apply_priority(
    revision: PolicyRevision | None, target: PriorityPolicy | None
) -> None:
    if revision is None or target is None:
        raise SystemExit(
            "Applying priority requires a declaration and an existing revision"
        )
    if revision.policy != target:
        try:
            revision = configure_priority(ROOT, target, revision.revision_id)
        except (PublicRawIngestionBusy, ValueError) as error:
            raise SystemExit(str(error)) from None
    print(json.dumps({"priority_revision": str(revision.revision_id)}))


def check_sensors(instance: dg.DagsterInstance) -> None:
    states = instance.all_instigator_state()
    for name in {SENSOR, *OTHER_SENSORS}:
        entries = [state for state in states if state.name == name]
        # Dagster may omit a sensor that has never been enabled and defaults to stopped.
        if not entries and name == "public_history_status_sensor":
            continue
        expected = "RUNNING" if name == SENSOR else "STOPPED"
        require(
            len(entries) == 1 and entries[0].status.value == expected,
            f"Expected exactly one {name} state with status {expected}",
        )


def daily_report(start: dt.date, end: dt.date) -> bool:
    result = read_daily_candles(
        ROOT, DailyCandleQuery(markets=MARKETS, start=start, end=end)
    )
    print(
        json.dumps(
            {
                "daily": [item.model_dump(mode="json") for item in result.days],
                "summary_rows": result.data.height,
            }
        )
    )
    return result.complete and all(
        item.availability == "available" and item.freshness == "current"
        for item in result.days
    )


def ledger(instance: dg.DagsterInstance, seed: StoredPlan) -> bool:
    records = instance.get_run_records(
        filters=dg.RunsFilter(tags={PLAN_TAG: str(seed.plan_id)}), limit=65
    )
    require(len(records) < 65, "Seed ledger exceeds expected bounded run history")
    scopes = {
        scope.key: scope.model_dump(mode="json") for _, scope in seed.config.scopes()
    }
    successes, active, keys = Counter(), Counter(), Counter()
    matching_runs = []
    for record in records:
        run = record.dagster_run
        phase, scope = run.tags.get(PHASE_TAG), run.tags.get(SCOPE_TAG)
        resources = run.run_config.get("resources", {})
        require(
            phase in JOBS
            and scope in scopes
            and run.job_name == JOBS[phase]
            and resources.get("candle_store", {}).get("config") == scopes[scope]
            and resources.get("bitvavo", {})
            .get("config", {})
            .get("public_request_mode", "anonymous")
            == "anonymous",
            f"Unexpected seed job, request mode or config: {run.run_id}",
        )
        run_key = run.tags.get("dagster/run_key")
        if run_key:
            keys[run_key] += 1
        if run.status not in FINISHED:
            active[phase, scope] += 1
        if (
            run.status == dg.DagsterRunStatus.SUCCESS
            and run.tags.get(ADMISSION_TAG) != "denied"
        ):
            successes[phase, scope] += 1
            matching_runs.append(
                {
                    "run_id": run.run_id,
                    "phase": phase,
                    "market": scopes[scope]["market"],
                    "run_key": run_key,
                }
            )
    require(
        all(
            count == 1
            for count in (*keys.values(), *successes.values(), *active.values())
        )
        and not (set(successes) & set(active)),
        "Duplicate seed run key, matching success, active slot, or rerun of a completed slot",
    )
    _, summary = next_requests(seed, records, set(JOBS), time.time())
    summary["matching_successes"] = matching_runs
    print(json.dumps(summary))
    data_ready = daily_report(START.date(), HANDOFF.date())
    return len(successes) == len(scopes) * len(JOBS) and data_ready


def recent(daily: IncrementalConfig) -> bool:
    now = dt.datetime.now(dt.UTC)
    # Give the producer two minutes to settle; read five closed positions.
    end = now.replace(second=0, microsecond=0) - dt.timedelta(minutes=2)
    start = max(HANDOFF, end - dt.timedelta(minutes=5))
    minute_ready = end > start
    if not minute_ready:
        print(json.dumps({"minute": "awaiting_first_settled_window"}))
    else:
        for market in MARKETS:
            result = read_minute_candles(
                ROOT, MinuteCandleQuery(market=market, start=start, end=end)
            )
            print(
                json.dumps(
                    {
                        "market": market,
                        "minute": [
                            item.model_dump(mode="json") for item in result.minutes
                        ],
                        "rows": result.data.height,
                    }
                )
            )
            minute_ready &= result.complete and all(
                item.freshness == "current" for item in result.minutes
            )
    cutoff = eligible_end(daily, now)
    if cutoff <= HANDOFF:
        print(json.dumps({"daily": "awaiting_first_settled_day"}))
        return minute_ready
    daily_ready = daily_report(cutoff.date() - dt.timedelta(days=1), cutoff.date())
    return minute_ready and daily_ready


def main(mode: str) -> int:
    daily = check_config()
    if mode == "seed_exists":
        return 0 if SEED_PATH.is_file() else 1
    if mode == "recent":
        return 0 if recent(daily) else 2
    seed = check_plans(fresh=mode == "preflight")
    with dg.DagsterInstance.get() as instance:
        if mode == "preflight":
            check_admission(instance, initialized=False)
            require(
                not instance.get_runs(
                    filters=dg.RunsFilter(
                        statuses=[
                            status
                            for status in dg.DagsterRunStatus
                            if status not in FINISHED
                        ]
                    ),
                    limit=1,
                ),
                "Unfinished run exists; do not bootstrap over live state",
            )
            return 0
        require(
            mode
            in {
                "ready",
                "ledger",
                "apply-operator-priority",
                "restore-bootstrap-priority",
            },
            "Unknown check mode",
        )
        require(
            seed is not None and PRIORITY.is_file(),
            "Missing seed plan or pinned priority revision",
        )
        operator_policy = load_operator_priority()
        revision = check_admission(instance, operator_policy)
        check_sensors(instance)
        if mode == "apply-operator-priority":
            apply_priority(revision, operator_policy)
        if mode == "restore-bootstrap-priority":
            apply_priority(revision, bootstrap_policy(ROOT))
        if mode == "ledger":
            return 0 if ledger(instance, seed) else 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1]))
