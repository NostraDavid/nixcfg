"""Run with the pinned CTB Python and web packages; only uses loopback and scratch."""

import http.client
import json
import os
import runpy
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Any
from urllib.parse import urlencode

from ctb_dagster_runtime.definitions import defs as ctb_defs
from ctb_dagster_runtime.planning import ADMISSION_TAG
from ctb_dagster_runtime.run_recovery import OWNER_TAG
from dagster import DagsterInstance, validate_run_config
from dagster._core.remote_representation.external import CompoundID
from dagster._core.storage.tags import GRPC_INFO_TAG
from dagster._core.workspace.permissions import Permissions
from websockets.sync.client import connect

HERE = Path(__file__).resolve().parent
ALLOWED_JOB = "bitvavo_raw_ticker_prices_job"
PRIVATE_JOB = "bitvavo_private_balance_capture_job"
ALLOWED_SCHEDULE = "bitvavo_recurring_ticker_prices"
UNLISTED_SCHEDULE = "bitvavo_recurring_unlisted"
WRONG_JOB_SCHEDULE = "bitvavo_recurring_ticker_book"
REPOSITORY = {
    "repositoryName": "__repository__",
    "repositoryLocationName": "ctb-producer",
}
INSTANCE_CONFIG = """\
telemetry:
  enabled: false
run_launcher:
  module: ctb_dagster_runtime.run_recovery
  class: ManagedRunLauncher
run_queue:
  max_concurrent_runs: 1
  dequeue_interval_seconds: 1
"""


@contextmanager
def service(
    command: list[str], root: Path, env: dict[str, str]
) -> Iterator[subprocess.Popen[bytes]]:
    with tempfile.TemporaryFile(mode="w+") as log:
        process = subprocess.Popen(  # noqa: S603 - fixed commands and a disposable environment
            [sys.executable, "-PsB", *command],
            cwd=root,
            env=env,
            start_new_session=True,
            stdout=log,
            stderr=subprocess.STDOUT,
        )
        try:
            yield process
        except Exception:
            log.seek(0)
            print(log.read(), file=sys.stderr)
            raise
        finally:
            try:
                os.killpg(process.pid, signal.SIGTERM)
                process.wait(timeout=15)
            except ProcessLookupError:
                process.wait()
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()


def call(
    port: int,
    query: str,
    variables: dict[str, object] | None = None,
    *,
    method: str = "POST",
    path: str = "/dagster/graphql",
) -> tuple[int, Any]:
    client = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        request = json.dumps({"query": query, "variables": variables})
        if method == "GET":
            path += "?" + urlencode({"query": query})
            request = None
        client.request(
            method, path, body=request, headers={"Content-Type": "application/json"}
        )
        response = client.getresponse()
        body = response.read()
        return response.status, json.loads(body) if response.status != 405 else None
    finally:
        client.close()


def launch_query(field: str) -> str:
    return f"""mutation Launch($params: ExecutionParams!) {{
      alias: {field}(executionParams: $params) {{
        __typename
        ... on LaunchRunSuccess {{run {{runId status}}}}
      }}
    }}"""


class OperatorIntegration(unittest.TestCase):
    def test_pinned_public_job_configs(self) -> None:
        policy = runpy.run_path(str(HERE / "operator_web.py"))
        self.assertEqual(
            {
                schedule.name: schedule.job_name
                for schedule in ctb_defs.get_repository_def().schedule_defs
            },
            policy["PUBLIC_SCHEDULE_JOBS"],
        )
        window = {"start": "2026-12-01T00:00:00Z", "end": "2026-12-01T01:00:00Z"}
        market = {"market": "BTC-EUR"}
        capture_job = "bitvavo_public_trade_capture_job"
        capture_scope = market | window
        capture_bounds = {"max_downloads": 1, "max_nodes": 1}

        def capture_config(config: dict[str, object]) -> dict[str, object]:
            return {"ops": {"advance_public_trade_capture": {"config": config}}}

        configs = {
            "bitvavo_candles_job": {"resources": {"candle_store": {"config": window}}},
            "bitvavo_raw_candles_job": {
                "resources": {"candle_store": {"config": window}}
            },
            "bitvavo_intraday_candles_job": {
                "ops": {"capture_intraday": {"config": {"scopes": [market | window]}}}
            },
            "bitvavo_order_book_snapshot_job": {
                "resources": {"order_book_store": {"config": market}}
            },
            "bitvavo_raw_order_book_job": {
                "resources": {"order_book_store": {"config": market}}
            },
            "bitvavo_order_book_report_job": {
                "resources": {"order_book_report_store": {"config": market}}
            },
            "bitvavo_raw_order_book_report_job": {
                "resources": {"order_book_report_store": {"config": market}}
            },
            "bitvavo_trade_report_job": market | window,
            "bitvavo_raw_trade_report_job": {
                "ops": {"bitvavo_raw_trade_report": {"config": market | window}}
            },
            "bitvavo_public_trade_rebuild_job": {
                "ops": {"rebuild_public_trade_capture": {"config": market | window}}
            },
            capture_job: capture_config(capture_scope | capture_bounds),
            "bitvavo_trades_job": {"resources": {"trade_store": {"config": window}}},
        }
        offline_jobs = {"bitvavo_public_trade_rebuild_job"}
        for layer in ("canonical", "normalized", "curated"):
            for ticker in ("ticker_prices", "ticker_book", "ticker_24h"):
                offline_jobs.add(f"bitvavo_{layer}_{ticker}_job")
            op = f"bitvavo_{layer}_trade_report"
            offline_jobs.add(f"{op}_job")
            configs[f"{op}_job"] = {"ops": {op: {"config": market | window}}}
            book_job = f"bitvavo_{layer}_order_book_report_job"
            offline_jobs.add(book_job)
            configs[book_job] = configs["bitvavo_raw_order_book_report_job"]
        self.assertLessEqual(offline_jobs | {capture_job}, policy["PUBLIC_JOBS"])
        self.assertTrue(
            policy["allows_run_config"](
                capture_job,
                capture_config(
                    capture_scope | capture_bounds | {"refresh_pending": False}
                ),
            )
        )
        for invalid_config in (
            {"max_downloads": 1},
            {"max_nodes": 1},
            capture_bounds | {"max_downloads": 2},
            capture_bounds | {"max_nodes": 2},
            capture_bounds | {"max_downloads": True},
            capture_bounds | {"max_nodes": "1"},
            capture_bounds | {"refresh_pending": True},
        ):
            with self.subTest(capture_config=invalid_config):
                self.assertFalse(
                    policy["allows_run_config"](
                        capture_job, capture_config(capture_scope | invalid_config)
                    )
                )
        for job_name in sorted(policy["PUBLIC_JOBS"]):
            with self.subTest(job=job_name):
                config = configs.get(job_name, {})
                self.assertTrue(policy["allows_run_config"](job_name, config))
                job = ctb_defs.resolve_job_def(job_name)
                self.assertEqual(
                    job.tags.get(ADMISSION_TAG) == "denied",
                    job_name in policy["NATIVE_DENIED_TAG_JOBS"],
                )
                native_config = validate_run_config(job, config)
                bitvavo = native_config["resources"].get("bitvavo")
                if job_name in offline_jobs:
                    self.assertNotIn("bitvavo", native_config["resources"])
                if bitvavo:
                    self.assertEqual(
                        bitvavo["config"]["public_request_mode"], "anonymous"
                    )

    def test_operator(self) -> None:
        scratch = Path("/tmp/opencode")  # noqa: S108 - mkdtemp creates a private directory
        with tempfile.TemporaryDirectory(
            prefix="ctb-operator-", dir=scratch
        ) as temporary:
            root = Path(temporary)
            self.exercise_operator(root)

    def exercise_operator(self, root: Path) -> None:
        home, web_tmp, daemon_tmp = (root / name for name in ("home", "web", "daemon"))
        for directory in (home, web_tmp, daemon_tmp):
            directory.mkdir(mode=0o700)
        config = home / "dagster.yaml"
        config.write_text(INSTANCE_CONFIG)
        workspace = root / "workspace.yaml"
        workspace.write_text(f"""\
load_from:
  - python_file:
      relative_path: {HERE / "operator_fixture.py"}
      attribute: defs
      location_name: ctb-producer
""")
        env = {
            "PATH": os.defpath,
            "HOME": str(home),
            "DAGSTER_HOME": str(home),
            "DAGSTER_DISABLE_TELEMETRY": "1",
            "PYTHONPATH": os.environ["PYTHONPATH"],
            "PYTHONNOUSERSITE": "1",
            "PYTHONSAFEPATH": "1",
            "PYTHONDONTWRITEBYTECODE": "1",
        }
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            port = listener.getsockname()[1]
        web = [
            str(HERE / "operator_web.py"),
            "-h",
            "127.0.0.1",
            "-p",
            str(port),
            "--path-prefix",
            "/dagster",
            "-w",
            str(workspace),
        ]
        web_env = dict(env, TMPDIR=str(web_tmp))
        config.write_text(
            INSTANCE_CONFIG.replace("max_concurrent_runs: 1", "max_concurrent_runs: 2")
        )
        with service(web, root, web_env) as unsafe:
            self.assertNotEqual(unsafe.wait(timeout=20), 0)
        config.write_text(INSTANCE_CONFIG)

        with service(web, root, web_env) as webserver:
            deadline = time.monotonic() + 30
            while True:
                try:
                    _, result = call(port, "{permissions {permission value}}")
                    break
                except ConnectionRefusedError:
                    if webserver.poll() is not None or time.monotonic() > deadline:
                        raise
                    time.sleep(0.1)
            self.assertEqual(
                {
                    item["permission"]: item["value"]
                    for item in result["data"]["permissions"]
                },
                {
                    permission.value: permission
                    in {
                        Permissions.LAUNCH_PIPELINE_EXECUTION,
                        Permissions.START_SCHEDULE,
                        Permissions.STOP_RUNNING_SCHEDULE,
                    }
                    for permission in Permissions
                },
            )
            self.assertEqual(
                call(port, "{permissions {permission}}", method="GET")[0], 405
            )
            self.exercise_schedules(port)
            run_id = self.exercise_graphql(port)

            daemon_env = dict(env, TMPDIR=str(daemon_tmp))
            with service(
                ["-m", "dagster._daemon", "run", "-w", str(workspace)], root, daemon_env
            ) as daemon:
                self.assertNotEqual(webserver.pid, daemon.pid)
                self.verify_handoff(port, run_id, daemon, home, daemon_tmp)

    def exercise_schedules(self, port: int) -> None:
        lookup = """query Schedule($selector: ScheduleSelector!) {
          scheduleOrError(scheduleSelector: $selector) {
            ... on Schedule {scheduleState {id status hasStartPermission hasStopPermission}}
          }
        }"""
        start = """mutation Start($selector: ScheduleSelector!) {
          alias: startSchedule(scheduleSelector: $selector) {
            __typename
            ... on ScheduleStateResult {scheduleState {status}}
          }
        }"""
        stop = """mutation Stop($id: String, $origin: String, $selector: String) {
          alias: stopRunningSchedule(id: $id, scheduleOriginId: $origin, scheduleSelectorId: $selector) {
            __typename
            ... on ScheduleStateResult {scheduleState {status}}
          }
        }"""
        allowed = dict(REPOSITORY, scheduleName=ALLOWED_SCHEDULE)

        def schedule_state(
            selector: dict[str, str], *, can_control: bool = True
        ) -> tuple[str, str]:
            _, result = call(port, lookup, {"selector": selector})
            state = result["data"]["scheduleOrError"]["scheduleState"]
            for field in ("hasStartPermission", "hasStopPermission"):
                self.assertIs(state[field], can_control, (selector, field))
            return state["id"], state["status"]

        allowed_state_id, status = schedule_state(allowed)
        self.assertEqual(status, "STOPPED")
        allowed_id = CompoundID.from_string(allowed_state_id)
        disallowed_ids = [
            schedule_state(dict(REPOSITORY, scheduleName=name), can_control=False)[0]
            for name in (UNLISTED_SCHEDULE, WRONG_JOB_SCHEDULE)
        ]
        unlisted_id = CompoundID.from_string(disallowed_ids[0])

        for selector in (
            dict(allowed, repositoryName="wrong"),
            dict(allowed, repositoryLocationName="wrong"),
            dict(allowed, scheduleName=UNLISTED_SCHEDULE),
            dict(allowed, scheduleName=WRONG_JOB_SCHEDULE),
        ):
            with self.subTest(start=selector):
                _, result = call(port, start, {"selector": selector})
                self.assertEqual(
                    result["data"]["alias"]["__typename"], "UnauthorizedError"
                )

        for stop_variables in (
            {"id": allowed_state_id},
            {"origin": allowed_id.remote_origin_id, "selector": allowed_id.selector_id},
        ):
            _, result = call(port, start, {"selector": allowed})
            self.assertEqual(
                result["data"]["alias"],
                {
                    "__typename": "ScheduleStateResult",
                    "scheduleState": {"status": "RUNNING"},
                },
            )
            for denied_stop in (
                *({"id": state_id} for state_id in disallowed_ids),
                {
                    "origin": allowed_id.remote_origin_id,
                    "selector": unlisted_id.selector_id,
                },
                {
                    "origin": unlisted_id.remote_origin_id,
                    "selector": allowed_id.selector_id,
                },
                {
                    "id": CompoundID(
                        remote_origin_id=allowed_id.remote_origin_id,
                        selector_id=unlisted_id.selector_id,
                    ).to_string()
                },
            ):
                with self.subTest(stop=denied_stop):
                    _, result = call(port, stop, denied_stop)
                    self.assertEqual(
                        result["data"]["alias"]["__typename"], "UnauthorizedError"
                    )
            self.assertEqual(schedule_state(allowed)[1], "RUNNING")
            _, result = call(port, stop, stop_variables)
            self.assertEqual(
                result["data"]["alias"],
                {
                    "__typename": "ScheduleStateResult",
                    "scheduleState": {"status": "STOPPED"},
                },
            )
            self.assertEqual(schedule_state(allowed)[1], "STOPPED")

    def exercise_graphql(self, port: int) -> str:
        selector = dict(REPOSITORY, jobName=ALLOWED_JOB)
        params = {
            "selector": selector,
            "executionMetadata": {
                "tags": [
                    {"key": "dagster/from_ui", "value": "true"},
                    {"key": ADMISSION_TAG, "value": "denied"},
                ]
            },
            "runConfigData": "resources: {bitvavo: {config: {public_request_mode: anonymous}}}",
        }
        launch = launch_query("launchRun")
        for field in ("launchRun", "launchPipelineExecution"):
            query = launch_query(field)
            for name in (PRIVATE_JOB, "__ASSET_JOB", "bitvavo_priority_policy_job"):
                with self.subTest(field=field, name=name):
                    denied = dict(params, selector=dict(REPOSITORY, pipelineName=name))
                    _, result = call(port, query, {"params": denied})
                    self.assertEqual(
                        result["data"]["alias"]["__typename"], "UnauthorizedError"
                    )

        batch = """mutation Launch($params: [ExecutionParams!]!) {
          launchMultipleRuns(executionParamsList: $params) {
            ... on LaunchMultipleRunsResult { launchMultipleRunsResult { __typename } }
          }
        }"""
        _, result = call(
            port,
            batch,
            {"params": [dict(params, selector=dict(selector, jobName=PRIVATE_JOB))]},
        )
        self.assertEqual(
            result["data"]["launchMultipleRuns"]["launchMultipleRunsResult"],
            [{"__typename": "UnauthorizedError"}],
        )

        for override in (
            {"selector": dict(selector, repositoryName="wrong")},
            {"selector": dict(selector, solidSelection=["generation_probe"])},
            {
                "selector": dict(
                    selector, assetSelection=[{"path": ["unapproved_asset"]}]
                )
            },
            {"stepKeys": ["generation_probe"]},
            {"executionMetadata": {"parentRunId": "parent"}},
            {"executionMetadata": {"rootRunId": "root"}},
            {
                "executionMetadata": {
                    "tags": [{"key": "dagster/from_ui", "value": "false"}]
                }
            },
            {
                "executionMetadata": {
                    "tags": [{"key": ADMISSION_TAG, "value": "allowed"}]
                }
            },
            {"runConfigData": "execution: {config: {in_process: {}}}"},
            {"runConfigData": "resources: {io_manager: {config: {base_dir: /tmp}}}"},
            {
                "runConfigData": "resources: {bitvavo: {config: {public_request_mode: consented_pool}}}"
            },
            {
                "runConfigData": "resources: {bitvavo: {config: {public_request_mode: anonymous_then_consented_pool}}}"
            },
            {
                "runConfigData": "ops: {generation_probe: {config: {public_request_mode: consented_pool}}}"
            },
            {
                "runConfigData": "ops: {generation_probe: {config: {value: {env: UNSET}}}}"
            },
            *(
                {"executionMetadata": {"tags": [{"key": key, "value": "fake"}]}}
                for key in (
                    "ctb/managed_generation",
                    "ctb/plan_id",
                    "dagster/run_key",
                    ".dagster/grpc_info",
                )
            ),
        ):
            with self.subTest(override=override):
                _, result = call(port, launch, {"params": params | override})
                self.assertEqual(
                    result["data"]["alias"]["__typename"], "UnauthorizedError"
                )

        _, result = call(port, launch, {"params": params})
        accepted = result["data"]["alias"]
        self.assertEqual(accepted["__typename"], "LaunchRunSuccess", result)
        self.assertEqual(accepted["run"]["status"], "QUEUED")
        run_id = accepted["run"]["runId"]
        for field in (
            f'deleteRun(runId: "{run_id}")',
            f'terminateRun(runId: "{run_id}", terminatePolicy: MARK_AS_CANCELED_IMMEDIATELY)',
            "launchRunReexecution",
            "reloadWorkspace",
            (
                'sensorDryRun(selectorData: {repositoryName: "__repository__",'
                ' repositoryLocationName: "ctb-producer", sensorName: "forbidden_sensor"})'
            ),
            (
                'startSensor(sensorSelector: {repositoryName: "__repository__",'
                ' repositoryLocationName: "ctb-producer", sensorName: "forbidden_sensor"})'
            ),
            (
                'scheduleDryRun(selectorData: {repositoryName: "__repository__",'
                f' repositoryLocationName: "ctb-producer", scheduleName: "{ALLOWED_SCHEDULE}"}})'
            ),
            (
                'resetSchedule(scheduleSelector: {repositoryName: "__repository__",'
                f' repositoryLocationName: "ctb-producer", scheduleName: "{ALLOWED_SCHEDULE}"}})'
            ),
        ):
            with self.subTest(field=field):
                _, result = call(port, "mutation {" + field + " {__typename}}")
                self.assertEqual(
                    result["errors"][0]["message"],
                    "Operation is disabled on the CTB Dagster operator endpoint.",
                )

        _, result = call(
            port,
            """query Preview($selector: ScheduleSelector!) {
          scheduleOrError(scheduleSelector: $selector) {
            ... on Schedule {futureTicks(limit: 1) {results {evaluationResult {__typename}}}}
          }
        }""",
            {"selector": dict(REPOSITORY, scheduleName=ALLOWED_SCHEDULE)},
        )
        self.assertEqual(
            result["errors"][0]["message"],
            "Operation is disabled on the CTB Dagster operator endpoint.",
        )
        status, result = call(
            port, "", path="/dagster/report_asset_materialization/unapproved_asset"
        )
        self.assertEqual(status, 401)
        self.assertEqual(
            result["error"], "Not authorized to report runless asset events."
        )

        with connect(
            f"ws://127.0.0.1:{port}/dagster/graphql",
            subprotocols=["graphql-ws"],
            proxy=None,
        ) as ws:
            ws.send(json.dumps({"type": "connection_init"}))
            self.assertEqual(json.loads(ws.recv(timeout=5))["type"], "connection_ack")
            ws.send(
                json.dumps(
                    {
                        "type": "start",
                        "id": "mutation",
                        "payload": {"query": launch, "variables": {"params": params}},
                    }
                )
            )
            self.assertEqual(json.loads(ws.recv(timeout=5))["type"], "error")

        _, result = call(port, "{runsOrError {... on Runs {results {runId status}}}}")
        self.assertEqual(
            result["data"]["runsOrError"]["results"],
            [{"runId": run_id, "status": "QUEUED"}],
        )
        return run_id

    def verify_handoff(
        self,
        port: int,
        run_id: str,
        daemon: subprocess.Popen[bytes],
        home: Path,
        daemon_tmp: Path,
    ) -> None:
        query = """query Run($id: ID!) {
          runOrError(runId: $id) {... on Run {status}}
        }"""
        deadline = time.monotonic() + 30
        while True:
            _, result = call(port, query, {"id": run_id})
            status = result["data"]["runOrError"]["status"]
            if status == "SUCCESS":
                break
            self.assertIn(status, {"QUEUED", "STARTING", "STARTED"})
            self.assertIsNone(daemon.poll())
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.1)

        # The API intentionally hides Dagster's internal socket tag.
        with DagsterInstance.from_config(str(home)) as instance:
            run = instance.get_run_by_id(run_id)
            self.assertIsNotNone(run)
            self.assertEqual(run.tags[ADMISSION_TAG], "denied")
            generation = json.loads(run.tags[OWNER_TAG])
            grpc = json.loads(run.tags[GRPC_INFO_TAG])
            events = {
                entry.event_log_entry.dagster_event_type.value
                for entry in instance.get_records_for_run(run_id).records
                if entry.event_log_entry.is_dagster_event
            }
        self.assertEqual(generation["pgid"], daemon.pid)
        self.assertEqual(generation["run_id"], run_id)
        self.assertEqual(Path(grpc["socket"]).parent, daemon_tmp)
        self.assertTrue(
            {
                "PIPELINE_ENQUEUED",
                "PIPELINE_STARTING",
                "STEP_SUCCESS",
                "PIPELINE_SUCCESS",
            }
            <= events
        )
        print("Verified native Launchpad tags and daemon-owned QUEUED → SUCCESS")


if __name__ == "__main__":
    unittest.main()
