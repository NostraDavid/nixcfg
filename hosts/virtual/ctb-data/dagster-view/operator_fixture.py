"""Provider-free variant of CTB's managed-generation recovery fixture."""

import json
import os

import dagster as dg
from ctb_dagster_runtime.planning import ADMISSION_TAG
from ctb_dagster_runtime.run_recovery import OWNER_TAG


@dg.resource(
    config_schema={"public_request_mode": dg.Field(str, default_value="anonymous")}
)
def bitvavo(context: dg.InitResourceContext) -> None:
    """Expose the real public resource's config without constructing a client."""
    if context.resource_config["public_request_mode"] != "anonymous":
        raise AssertionError("The fixture must receive anonymous configuration")


@dg.op(required_resource_keys={"bitvavo"})
def generation_probe(context: dg.OpExecutionContext) -> None:
    owner = json.loads(context.run.tags[OWNER_TAG])
    if owner["run_id"] != context.run.run_id:
        raise AssertionError("The launcher's generation must match the run ID")
    if not os.getpgrp() == os.getsid(0) == os.getpgid(os.getppid()) == owner["pgid"]:
        raise AssertionError(
            "The step and its parent must belong to the producer session"
        )


@dg.job(resource_defs={"bitvavo": bitvavo}, tags={ADMISSION_TAG: "denied"})
def bitvavo_raw_ticker_prices_job() -> None:
    generation_probe()


@dg.op
def unexpected_execution() -> None:
    raise AssertionError("This definition must not run")


@dg.job
def bitvavo_ticker_prices_job() -> None:
    unexpected_execution()


@dg.job
def bitvavo_private_balance_capture_job() -> None:
    unexpected_execution()


@dg.asset
def unapproved_asset() -> None:
    raise AssertionError("The implicit asset job must not run")


@dg.sensor(job=bitvavo_raw_ticker_prices_job)
def forbidden_sensor() -> dg.SkipReason:
    raise AssertionError("No sensor evaluation from the operator webserver")


@dg.schedule(job=bitvavo_ticker_prices_job, cron_schedule="0 0 1 1 *")
def bitvavo_recurring_ticker_prices() -> dg.SkipReason:
    raise AssertionError("Starting a schedule must not evaluate it")


@dg.schedule(job=bitvavo_raw_ticker_prices_job, cron_schedule="0 0 1 1 *")
def bitvavo_recurring_unlisted() -> dg.SkipReason:
    raise AssertionError("No schedule evaluation from the operator webserver")


@dg.schedule(job=bitvavo_raw_ticker_prices_job, cron_schedule="0 0 1 1 *")
def bitvavo_recurring_ticker_book() -> dg.SkipReason:
    # This allowlisted name deliberately points at the wrong public job.
    raise AssertionError("No schedule evaluation from the operator webserver")


defs = dg.Definitions(
    assets=[unapproved_asset],
    jobs=[bitvavo_raw_ticker_prices_job, bitvavo_private_balance_capture_job],
    sensors=[forbidden_sensor],
    schedules=[
        bitvavo_recurring_ticker_prices,
        bitvavo_recurring_unlisted,
        bitvavo_recurring_ticker_book,
    ],
)
