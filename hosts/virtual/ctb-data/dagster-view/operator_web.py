"""Dagster 1.13.31 webserver for queuing CTB's public ingestion jobs."""

from __future__ import annotations

import os
from collections.abc import Mapping
from pathlib import Path
from typing import TYPE_CHECKING, Never

import dagster
import dagster_graphql
import dagster_webserver
from ctb_dagster_runtime.planning import ADMISSION_TAG
from ctb_dagster_runtime.run_recovery import ManagedRunLauncher
from dagster._core.remote_origin import ManagedGrpcPythonEnvCodeLocationOrigin
from dagster._core.run_coordinator import QueuedRunCoordinator
from dagster._core.workspace import permissions
from dagster_graphql.implementation.execution import launch_execution
from dagster_graphql.implementation.utils import UserFacingGraphQLError
from dagster_graphql.schema.errors import GrapheneUnauthorizedError
from dagster_graphql.schema.roots import mutation
from dagster_webserver.cli import main as webserver_main
from dagster_webserver.webserver import DagsterWebserver
from graphql import GraphQLError
from starlette.responses import PlainTextResponse

if TYPE_CHECKING:
    from dagster import DagsterInstance
    from dagster_graphql.implementation.utils import ExecutionParams
    from dagster_graphql.schema.runs import GrapheneLaunchRunSuccess
    from dagster_graphql.schema.util import ResolveInfo
    from graphene import Schema
    from starlette.requests import Request
    from starlette.responses import Response

VERSION = "1.13.31"
LOCATION = "ctb-producer"
REPOSITORY = "__repository__"
PUBLIC_JOBS = frozenset(
    {
        "bitvavo_market_catalogue_job",
        "bitvavo_asset_catalogue_job",
        "bitvavo_server_time_job",
        "bitvavo_raw_market_catalogue_job",
        "bitvavo_raw_asset_catalogue_job",
        "bitvavo_raw_server_time_job",
        "bitvavo_candles_job",
        "bitvavo_raw_candles_job",
        "bitvavo_intraday_candles_job",
        "bitvavo_ticker_prices_job",
        "bitvavo_ticker_book_job",
        "bitvavo_ticker_24h_job",
        "bitvavo_raw_ticker_prices_job",
        "bitvavo_raw_ticker_book_job",
        "bitvavo_raw_ticker_24h_job",
        "bitvavo_canonical_ticker_prices_job",
        "bitvavo_normalized_ticker_prices_job",
        "bitvavo_curated_ticker_prices_job",
        "bitvavo_order_book_snapshot_job",
        "bitvavo_order_book_report_job",
        "bitvavo_raw_order_book_report_job",
        "bitvavo_trades_job",
        "bitvavo_trade_report_job",
        "bitvavo_raw_trade_report_job",
    }
)
CTB_RESOURCES = frozenset(
    {
        "bitvavo",
        "raw_store",
        "candle_store",
        "trade_store",
        "order_book_store",
        "order_book_report_store",
        "ticker_price_store",
        "ticker_book_store",
        "ticker_24h_store",
    }
)
TRADE_REPORT_FIELDS = {
    "market",
    "start",
    "end",
    "limit",
    "trade_id_from",
    "trade_id_to",
    "refresh_existing",
}
NATIVE_DENIED_TAG_JOBS = {
    "bitvavo_ticker_prices_job",
    "bitvavo_ticker_book_job",
    "bitvavo_ticker_24h_job",
    "bitvavo_trade_report_job",
    "bitvavo_raw_ticker_prices_job",
    "bitvavo_raw_ticker_book_job",
    "bitvavo_raw_ticker_24h_job",
    "bitvavo_raw_order_book_report_job",
    "bitvavo_raw_trade_report_job",
}
LAUNCH_FIELDS = {"launchRun", "launchPipelineExecution", "launchMultipleRuns"}


def uses_public_config(value: object) -> bool:
    if isinstance(value, Mapping):
        return "env" not in value and all(
            (key != "public_request_mode" or child == "anonymous")
            and uses_public_config(child)
            for key, child in value.items()
        )
    if isinstance(value, list):
        return all(uses_public_config(child) for child in value)
    return True


def allows_run_config(job_name: str, config: Mapping[str, object]) -> bool:
    if job_name == "bitvavo_trade_report_job":
        # This job's native config mapping takes provider parameters at the root.
        return config.keys() <= TRADE_REPORT_FIELDS and uses_public_config(config)

    # Keep Dagster's executor, loggers, run inputs and filesystem IO manager
    # on their trusted job defaults. Launchpad may send empty sections.
    if any(
        value != {} for key, value in config.items() if key not in {"ops", "resources"}
    ):
        return False
    resources = config.get("resources", {})
    ops = config.get("ops", {})
    return (
        isinstance(resources, Mapping)
        and resources.keys() <= CTB_RESOURCES
        and isinstance(ops, Mapping)
        and all(
            isinstance(op, Mapping) and op.keys() <= {"config"} for op in ops.values()
        )
        and uses_public_config(config)
    )


def require_queue(instance: DagsterInstance) -> None:
    if type(instance.run_coordinator) is not QueuedRunCoordinator:
        raise RuntimeError("CTB operator requires the native QueuedRunCoordinator")
    queue = instance.get_concurrency_config().run_queue_config
    if queue is None or queue.max_concurrent_runs != 1:
        raise RuntimeError("CTB operator requires a one-run queue")
    if type(instance.run_launcher) is not ManagedRunLauncher:
        raise RuntimeError("CTB operator requires ManagedRunLauncher")


async def launch_public_job(
    info: ResolveInfo, params: ExecutionParams
) -> GrapheneLaunchRunSuccess:
    selector = params.selector
    metadata = params.execution_metadata
    tags = dict(metadata.tags)
    if (
        selector.job_name in NATIVE_DENIED_TAG_JOBS
        and tags.get(ADMISSION_TAG) == "denied"
    ):
        # Launchpad echoes this job default. Let Dagster apply the trusted value.
        del tags[ADMISSION_TAG]
    if (
        selector.location_name != LOCATION
        or selector.repository_name != REPOSITORY
        or selector.job_name not in PUBLIC_JOBS
        or selector.is_subset_selection
        or params.mode not in (None, "default")
        or params.step_keys
        or metadata.run_id
        or metadata.root_run_id
        or metadata.parent_run_id
        or any(
            key.startswith(("ctb/", "dagster/", ".dagster/"))
            and (key, value) != ("dagster/from_ui", "true")
            for key, value in tags.items()
        )
        or not allows_run_config(selector.job_name, params.run_config)
    ):
        raise UserFacingGraphQLError(GrapheneUnauthorizedError())
    require_queue(info.context.instance)
    return await launch_execution.launch_pipeline_execution(
        info, params._replace(execution_metadata=metadata._replace(tags=tags))
    )


def reject_operation(*_args: object, **_kwargs: object) -> Never:
    raise GraphQLError("Operation is disabled on the CTB Dagster operator endpoint.")


def reject_local_launch(*_args: object, **_kwargs: object) -> Never:
    raise RuntimeError("The CTB operator webserver may only enqueue runs")


def install_policy() -> None:
    if (
        {
            dagster.__version__,
            dagster_graphql.__version__,
            dagster_webserver.__version__,
        }
        != {VERSION}
        or mutation.launch_pipeline_execution
        is not launch_execution.launch_pipeline_execution
        or not permissions.EDITOR_PERMISSIONS.get(
            permissions.Permissions.LAUNCH_PIPELINE_EXECUTION
        )
    ):
        raise RuntimeError("Unsupported Dagster operator version or launch API")

    home = Path(os.environ["DAGSTER_HOME"])
    if not home.is_absolute() or not (home / "dagster.yaml").is_file():
        raise RuntimeError("CTB operator requires a configured absolute DAGSTER_HOME")

    # The pinned workspace request contexts still apply native Dagster permission checks.
    for permission in permissions.EDITOR_PERMISSIONS:
        permissions.EDITOR_PERMISSIONS[permission] = (
            permission == permissions.Permissions.LAUNCH_PIPELINE_EXECUTION
        )
    mutation.launch_pipeline_execution = launch_public_job
    ManagedRunLauncher.launch_run = reject_local_launch
    ManagedRunLauncher.resume_run = reject_local_launch

    restrict_webserver(home)


def restrict_webserver(home: Path) -> None:
    build_schema = DagsterWebserver.build_graphql_schema
    graphql_http_endpoint = DagsterWebserver.graphql_http_endpoint

    async def operator_graphql_http_endpoint(
        self: DagsterWebserver, request: Request
    ) -> Response:
        if request.method != "POST":
            return PlainTextResponse(
                "Method Not Allowed", status_code=405, headers={"Allow": "POST"}
            )
        return await graphql_http_endpoint(self, request)

    def build_operator_schema(self: DagsterWebserver) -> Schema:
        process = self._process_context
        require_queue(process.instance)
        if Path(process.instance.root_directory).resolve() != home.resolve():
            raise RuntimeError("CTB operator must use the configured Dagster instance")
        with process.create_request_context() as request:
            if (
                process.code_location_names != [LOCATION]
                or not isinstance(
                    request.get_code_location(LOCATION).origin,
                    ManagedGrpcPythonEnvCodeLocationOrigin,
                )
                or {key for key, value in request.permissions.items() if value.enabled}
                != {permissions.Permissions.LAUNCH_PIPELINE_EXECUTION}
            ):
                raise RuntimeError("Unsupported CTB operator workspace or permissions")

        schema = build_schema(self)
        fields = schema.graphql_schema.mutation_type.fields
        if any(
            name not in fields or not callable(fields[name].resolve)
            for name in LAUNCH_FIELDS
        ):
            raise RuntimeError("Unsupported Dagster operator GraphQL schema")
        # Also deny mutations with no native permission gate (for example setNuxSeen).
        for name, field in fields.items():
            if name not in LAUNCH_FIELDS:
                field.resolve = reject_operation
        # Schedule future-tick evaluation can execute user code from a query.
        schema.graphql_schema.get_type("DryRunInstigationTick").fields[
            "evaluationResult"
        ].resolve = reject_operation
        return schema

    DagsterWebserver.build_graphql_schema = build_operator_schema
    DagsterWebserver.graphql_http_endpoint = operator_graphql_http_endpoint


if __name__ == "__main__":
    install_policy()
    webserver_main()
