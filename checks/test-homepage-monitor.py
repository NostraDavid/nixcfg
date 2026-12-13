#!/usr/bin/env python3
"""Check freshness, credential boundaries and the sanitized monitoring API."""

import contextlib
import importlib.util
import io
import json
import re
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from collections.abc import Iterator
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
spec = importlib.util.spec_from_file_location(
    "homepage_monitor", Path(sys.path[0]) / "homepage-monitor.py"
)
assert spec is not None and spec.loader is not None
monitor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(monitor)
maintenance_spec = importlib.util.spec_from_file_location(
    "openbao_maintenance", Path(sys.path[0]) / "openbao-maintain.py"
)
assert maintenance_spec is not None and maintenance_spec.loader is not None
maintenance = importlib.util.module_from_spec(maintenance_spec)
maintenance_spec.loader.exec_module(maintenance)


def systemd_state(state: str = "active", invocation: str = "a", job: str = "") -> bytes:
    return f"ActiveState={state}\nJob={job}\nInvocationID={invocation * 32}\n".encode()


class MonitoringTests(unittest.TestCase):
    @contextlib.contextmanager
    def collection(
        self,
    ) -> Iterator[tuple[Path, Path, mock.Mock, mock.Mock, mock.Mock, io.StringIO]]:
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            network = directory / "nextcloud.json"
            network.write_text('{"hostName": "nextcloud.test"}')
            state = directory / "state"
            state.mkdir()
            monitor.atomic(
                state / "approle.json",
                b'{"role_id": "fixture-role", "secret_id": "fixture-secret"}',
            )
            now = time.time()
            monitor.atomic(
                state / "offhost-backup.json",
                json.dumps(
                    {"checked_at": now, "last_success": now - 60, "result": "success"}
                ).encode(),
            )
            client = mock.Mock()
            client.token = ""
            certificate = mock.Mock(
                side_effect=lambda item: (item[0], {"status": "OK", "days": 45})
            )
            with (
                mock.patch.object(monitor, "RUNTIME", directory),
                mock.patch.object(monitor, "STATE", state),
                mock.patch.object(monitor, "Bao", return_value=client),
                mock.patch.object(monitor, "certificate", certificate),
                mock.patch.object(monitor, "run") as run,
                contextlib.redirect_stderr(io.StringIO()) as errors,
            ):
                yield directory, network, client, certificate, run, errors

    def vault_responses(self) -> dict:
        now = time.time() - 60
        stamp = monitor.dt.datetime.fromtimestamp(now, monitor.dt.UTC).isoformat()
        credential = {
            "username": "homepage@pve!dashboard",
            "password": "fixture-password",
        }
        return {
            "auth/approle/login": {"auth": {"client_token": "fixture-token"}},
            "auth/token/revoke-self": {},
            "services/data/homepage/proxmox": {"data": {"data": credential}},
            "services/data/homepage/pihole": {"data": {"data": credential}},
            **{
                f"status/data/{name}": {"data": {"data": {"applied_at": now}}}
                for name in monitor.SERVICES
            },
            **{
                f"ldap/static-role/{name}": {"data": {"last_vault_rotation": stamp}}
                for name in monitor.SERVICES
            },
        }

    def test_openbao_deadline_keeps_independent_snapshot_fresh(self) -> None:
        for operation in (
            "auth/approle/login",
            "services/data/homepage/proxmox",
            "auth/token/revoke-self",
        ):
            with self.subTest(operation=operation), self.collection() as fixture:
                directory, network, client, certificate, run, errors = fixture
                status = directory / "status.json"
                status.write_text(
                    json.dumps(
                        {
                            "checked_at": time.time() - 181,
                            "ldap": {"status": "OK", "last": "old"},
                        }
                    )
                )
                run.side_effect = [
                    b"192.168.2.111\n",
                    systemd_state(),
                    systemd_state(),
                    b"",
                ]
                responses = self.vault_responses()

                def request(
                    path: str,
                    _data: dict | None = None,
                    *,
                    blocked: str = operation,
                    responses: dict = responses,
                ) -> dict:
                    if path == blocked:
                        time.sleep(0.5)
                        raise AssertionError("OpenBao phase deadline did not interrupt")
                    return responses[path]

                client.request.side_effect = request
                work_seconds = 5 if operation == "auth/token/revoke-self" else 0.1
                with (
                    mock.patch.object(monitor, "OPENBAO_SECONDS", work_seconds),
                    mock.patch.object(monitor, "REVOKE_SECONDS", 0.1),
                    mock.patch.object(
                        monitor, "backup", wraps=monitor.backup
                    ) as backup,
                ):
                    run.attach_mock(certificate, "certificate")
                    run.attach_mock(backup, "backup")
                    run.attach_mock(client.request, "request")
                    monitor.collect(network)
                site_count = len(monitor.SITES) + 2  # Headlamp and Nextcloud
                self.assertEqual(certificate.call_count, site_count)
                self.assertEqual(
                    [call[0] for call in run.mock_calls[: site_count + 3]],
                    ["certificate"] * site_count + ["", "backup", "request"],
                )
                self.assertEqual(
                    run.call_args_list[0].kwargs["timeout"], monitor.DNS_SECONDS
                )
                result = json.loads(status.read_text())
                self.assertTrue(monitor.fresh(result["checked_at"], 5, time.time()))
                self.assertEqual(result["certificates"]["nextcloud"]["days"], 45)
                self.assertEqual(result["dns"]["status"], "OK")
                self.assertEqual(result["backup"]["status"], "OK")
                if operation != "auth/approle/login":
                    self.assertEqual(result["ldap"]["status"], "OK")
                    self.assertNotEqual(result["ldap"]["last"], "old")
                    self.assertEqual(result["rotation"]["status"], "OK")
                    client.request.assert_called_with("auth/token/revoke-self", {})
                else:
                    self.assertEqual(
                        result["ldap"], {"status": "Onbekend", "last": None}
                    )
                    self.assertEqual(result["rotation"], result["ldap"])
                self.assertEqual(result["credentials"]["status"], "Fout")
                self.assertIn(
                    operation, [call.args[0] for call in client.request.call_args_list]
                )
                self.assertIn("revocation incomplete", errors.getvalue())

    def test_deadline_interrupts_a_real_loopback_response_body(self) -> None:
        release = threading.Event()
        started = threading.Event()

        class StalledResponse(monitor.Handler):
            def do_GET(self) -> None:  # noqa: N802 -- Standard library handler hook.
                self.send_response(200)
                self.send_header("Content-Length", "100")
                self.end_headers()
                self.wfile.write(b"{")
                started.set()
                release.wait(timeout=3)

        with monitor.http.server.ThreadingHTTPServer(
            ("127.0.0.1", 0), StalledResponse
        ) as server:
            client = monitor.Bao(f"http://127.0.0.1:{server.server_port}")
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                with (
                    self.assertRaises(monitor.OpenBaoDeadlineError),
                    monitor.openbao_deadline(1),
                ):
                    client.request("fixture")
                self.assertTrue(started.is_set())
            finally:
                release.set()
                server.shutdown()
                worker.join()

    def test_certificate_deadline_keeps_completed_probes(self) -> None:
        release = threading.Event()

        def probe(item: tuple[str, str]) -> tuple[str, dict]:
            if item[0] == "slow":
                release.wait(timeout=2)
            return item[0], {"status": "OK", "days": 45}

        try:
            with (
                mock.patch.object(monitor, "certificate", side_effect=probe),
                mock.patch.object(monitor, "CERTIFICATE_SECONDS", 0.25),
            ):
                result = monitor.certificates({"slow": "slow.test", "ok": "ok.test"})
            self.assertEqual(
                result,
                {
                    "slow": {"status": "Fout", "days": "?"},
                    "ok": {"status": "OK", "days": 45},
                },
            )
        finally:
            release.set()

    def test_timed_out_restart_is_confirmed_without_requeuing(self) -> None:
        for observe_pending in (False, True):
            with (
                self.subTest(observe_pending=observe_pending),
                self.collection() as fixture,
            ):
                directory, network, client, _, run, _ = fixture
                responses = self.vault_responses()
                client.request.side_effect = (
                    lambda path, _data=None, responses=responses: responses[path]
                )
                dns = b"192.168.2.111\n"
                run.side_effect = [
                    dns,
                    systemd_state(),
                    systemd_state(),
                    monitor.subprocess.TimeoutExpired("systemctl", 2),
                    *([dns, systemd_state(job="123")] if observe_pending else []),
                    dns,
                    systemd_state(invocation="b"),
                ]
                status_path = directory / "status.json"
                monitor.collect(network)
                status = json.loads(status_path.read_text())
                self.assertEqual(status["credentials"]["status"], "Fout")
                self.assertEqual(status["rotation"]["status"], "OK")
                self.assertEqual(
                    (directory / "credentials.pending").stat().st_mode & 0o777, 0o600
                )
                if observe_pending:
                    monitor.collect(network)
                    self.assertEqual(
                        json.loads(status_path.read_text())["credentials"]["status"],
                        "Fout",
                    )
                monitor.collect(network)
                self.assertEqual(
                    json.loads(status_path.read_text())["credentials"]["status"], "OK"
                )
                commands = [call.args[0][1] for call in run.call_args_list]
                self.assertEqual(commands.count("try-restart"), 1)
                self.assertNotIn("restart", commands)
                self.assertFalse((directory / "credentials.pending").exists())

    def test_failed_credential_restart_retries_the_same_bytes(self) -> None:
        with self.collection() as fixture:
            directory, network, client, _, run, _ = fixture
            responses = self.vault_responses()
            client.request.side_effect = lambda path, _data=None: responses[path]
            run.side_effect = [
                b"192.168.2.111\n",
                systemd_state(),
                systemd_state(),
                RuntimeError("restart job failed"),
                b"192.168.2.111\n",
                systemd_state("failed", invocation="f"),
                b"",
                b"192.168.2.111\n",
                systemd_state(invocation="b"),
                b"192.168.2.111\n",
            ]
            credentials = directory / "credentials.env"
            status = directory / "status.json"
            monitor.collect(network)
            self.assertEqual(
                json.loads(status.read_text())["credentials"]["status"], "Fout"
            )
            self.assertEqual(credentials.stat().st_mode & 0o777, 0o600)
            self.assertFalse((directory / "credentials.applied").exists())
            written = credentials.stat().st_ino
            monitor.collect(network)
            self.assertEqual(
                json.loads(status.read_text())["credentials"]["status"], "Fout"
            )
            monitor.collect(network)
            self.assertEqual(
                json.loads(status.read_text())["credentials"]["status"], "OK"
            )
            self.assertEqual(credentials.stat().st_ino, written)
            self.assertEqual(
                (directory / "credentials.applied").stat().st_mode & 0o777, 0o600
            )
            monitor.collect(network)
            self.assertEqual(run.call_count, 10)
            self.assertEqual(
                run.call_args_list[3],
                mock.call(
                    [
                        "systemctl",
                        "try-restart",
                        "--no-block",
                        "--job-mode=fail",
                        monitor.DASHBOARD,
                    ],
                    timeout=monitor.SYSTEMCTL_SECONDS,
                ),
            )
            self.assertEqual(
                run.call_args_list[6],
                mock.call(
                    [
                        "systemctl",
                        "restart",
                        "--no-block",
                        "--job-mode=fail",
                        monitor.DASHBOARD,
                    ],
                    timeout=monitor.SYSTEMCTL_SECONDS,
                ),
            )
            self.assertEqual(
                client.request.call_args_list.count(
                    mock.call("auth/token/revoke-self", {})
                ),
                4,
            )

    def test_inactive_dashboard_does_not_confirm_existing_credentials(self) -> None:
        with self.collection() as fixture:
            directory, network, client, _, run, _ = fixture
            responses = self.vault_responses()
            client.request.side_effect = lambda path, _data=None: responses[path]
            content = responses["services/data/homepage/proxmox"]["data"]["data"]
            monitor.atomic(
                directory / "credentials.env", monitor.environment(content, content)
            )
            run.side_effect = [
                b"192.168.2.111\n",
                systemd_state("inactive", invocation="0"),
                b"192.168.2.111\n",
                systemd_state(invocation="b"),
            ]
            monitor.collect(network)
            status = json.loads((directory / "status.json").read_text())
            self.assertEqual(status["credentials"]["status"], "Fout")
            self.assertFalse((directory / "credentials.applied").exists())
            monitor.collect(network)
            status = json.loads((directory / "status.json").read_text())
            self.assertEqual(status["credentials"]["status"], "OK")
            self.assertEqual(run.call_count, 4)

    def test_new_credentials_wait_for_the_pending_restart(self) -> None:
        with self.collection() as fixture:
            directory, network, client, _, run, _ = fixture
            responses = self.vault_responses()
            client.request.side_effect = lambda path, _data=None: responses[path]
            dns = b"192.168.2.111\n"
            run.side_effect = [
                dns,
                systemd_state(),
                systemd_state(),
                b"",
                dns,
                systemd_state(job="123"),
                dns,
                systemd_state(invocation="b"),
                systemd_state(invocation="b"),
                b"",
                dns,
                systemd_state(invocation="c"),
            ]
            credentials = directory / "credentials.env"
            status = directory / "status.json"
            monitor.collect(network)
            original = credentials.stat().st_ino
            responses["services/data/homepage/pihole"] = {
                "data": {"data": {"password": "replacement-fixture"}}
            }
            monitor.collect(network)
            self.assertEqual(credentials.stat().st_ino, original)
            monitor.collect(network)
            self.assertNotEqual(credentials.stat().st_ino, original)
            self.assertEqual(
                json.loads(status.read_text())["credentials"]["status"], "Fout"
            )
            monitor.collect(network)
            self.assertEqual(
                json.loads(status.read_text())["credentials"]["status"], "OK"
            )
            commands = [call.args[0][1] for call in run.call_args_list]
            self.assertEqual(commands.count("try-restart"), 2)

    def test_failed_backup_verification_never_counts_as_success(self) -> None:
        for failed in (True, False):
            with tempfile.TemporaryDirectory() as temporary:
                directory = Path(temporary)

                def verify(
                    command: list,
                    directory: Path = directory,
                    failed: bool = failed,
                    **_: object,
                ) -> object:
                    self.assertFalse(list((directory / "backups").glob("*.tar.age")))
                    self.assertTrue(Path(command[-1]).is_file())
                    return maintenance.subprocess.CompletedProcess(command, int(failed))

                with (
                    mock.patch.object(
                        maintenance,
                        "remote",
                        return_value=b"age-encryption.org/v1\nfixture",
                    ),
                    mock.patch.object(
                        maintenance.subprocess, "run", side_effect=verify
                    ),
                    contextlib.redirect_stdout(io.StringIO()),
                ):
                    if failed:
                        with self.assertRaises(RuntimeError):
                            maintenance.backup(directory)
                    else:
                        maintenance.backup(directory)
                self.assertEqual(
                    len(list((directory / "backups").glob("*.tar.age"))),
                    int(not failed),
                )
                self.assertEqual(
                    len(list((directory / "backups").iterdir())), int(not failed)
                )

    def test_policy_excludes_ldap_passwords_and_wildcard_access(self) -> None:
        policy = (
            Path(__file__).resolve().parents[1] / "features/homepage/policy.hcl"
        ).read_text()
        paths = re.findall(r'path "([^"]+)"', policy)
        self.assertEqual(
            set(paths),
            {
                "services/data/homepage/proxmox",
                "services/data/homepage/pihole",
                "status/data/forgejo-reader",
                "status/data/proxmox-reader",
                "ldap/static-role/forgejo-reader",
                "ldap/static-role/proxmox-reader",
                "auth/token/revoke-self",
            },
        )
        self.assertEqual(policy.count('["read"]'), 6)
        self.assertEqual(policy.count('["update"]'), 1)
        self.assertNotIn("static-cred", policy)
        self.assertNotIn("*", policy)

    def test_freshness_rejects_stale_future_and_invalid_values(self) -> None:
        for invalid in (None, True, "100", float("nan"), float("inf"), 0, 301, -1):
            self.assertFalse(monitor.fresh(invalid, 60, 100), invalid)
        self.assertTrue(monitor.fresh(99, 60, 100))

    def test_certificate_error_is_sanitized_and_does_not_escape(self) -> None:
        with mock.patch.object(
            monitor.socket,
            "create_connection",
            side_effect=OSError("private diagnostic"),
        ):
            name, value = monitor.certificate(("home", "home.powerlan.empire"))
        self.assertEqual((name, value["status"], value["days"]), ("home", "Fout", "?"))
        self.assertNotIn("private", json.dumps(value))

    def test_headlamp_certificate_probe_follows_canonical_host(self) -> None:
        with (
            tempfile.TemporaryDirectory() as temporary,
            mock.patch.object(monitor, "RUNTIME", Path(temporary)),
            mock.patch.object(
                monitor,
                "certificate",
                side_effect=lambda item: (item[0], {"status": "OK"}),
            ) as certificate,
            mock.patch.object(monitor, "run", return_value=b"192.168.2.111\n"),
            mock.patch.object(monitor, "Bao", side_effect=ValueError),
            mock.patch.object(monitor, "private_json", side_effect=OSError),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            monitor.collect(monitor.NEXTCLOUD_NETWORK, monitor.HEADLAMP_NETWORK)
            status = json.loads((Path(temporary) / "status.json").read_text())
        certificate.assert_any_call(("k3s", "headlamp.powerlan.empire"))
        self.assertNotIn(
            mock.call(("k3s", "k3s.powerlan.empire")), certificate.call_args_list
        )
        self.assertEqual(status["certificates"]["k3s"]["status"], "OK")

    def test_env_has_only_own_credentials_and_rejects_injection(self) -> None:
        proxmox = {
            "username": "homepage@pve!dashboard",
            "password": "token-value-12345",
        }
        value = monitor.environment(proxmox, {"password": "app-password-12345"})
        self.assertEqual(value.count(b"\n"), 3)
        self.assertNotIn(b"BAO_TOKEN", value)
        for invalid in ("x\nHOME=evil", "$(id)", 'bad"value', "", "a"):
            with self.assertRaises(ValueError):
                monitor.environment(proxmox, {"password": invalid})
        with self.assertRaises(ValueError):
            monitor.environment(
                proxmox | {"username": "root@pam!admin"},
                {"password": "app-password-12345"},
            )

    def test_backup_requires_recent_report_and_successful_backup(self) -> None:
        data = {"checked_at": 10000, "last_success": 9000, "result": "success"}
        self.assertEqual(monitor.backup(data, 10000)["status"], "OK")
        for changes in (
            {"checked_at": 0},
            {"last_success": 0},
            {"result": "exit-code"},
        ):
            self.assertEqual(monitor.backup(data | changes, 10000)["status"], "Fout")

    def test_ldap_and_rotation_exclude_password_fingerprints(self) -> None:
        now = time.time()
        stamp = monitor.dt.datetime.fromtimestamp(
            now - 3600, monitor.dt.UTC
        ).isoformat()
        client = mock.Mock()
        client.request.side_effect = lambda path: (
            {"data": {"data": {"applied_at": now - 30, "password_sha256": "private"}}}
            if path.startswith("status/")
            else {"data": {"last_vault_rotation": stamp}}
        )
        with mock.patch.object(monitor.time, "time", return_value=now):
            ldap, rotation = monitor.rotation(client)
        self.assertEqual((ldap["status"], rotation["status"]), ("OK", "OK"))
        self.assertNotIn("private", json.dumps([ldap, rotation]))
        with mock.patch.object(monitor.time, "time", return_value=now + 100000):
            self.assertEqual(monitor.rotation(client)[0]["status"], "Fout")

    def test_api_never_serves_stale_status_or_private_files(self) -> None:
        with (
            tempfile.TemporaryDirectory() as temporary,
            mock.patch.object(monitor, "RUNTIME", Path(temporary)),
        ):
            path = Path(temporary) / "status.json"
            path.write_text(
                json.dumps({"checked_at": time.time(), "dns": {"status": "OK"}})
            )
            (Path(temporary) / "credentials.env").write_text("SECRET=private")
            server = monitor.http.server.ThreadingHTTPServer(
                ("127.0.0.1", 0), monitor.Handler
            )
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                address = f"http://127.0.0.1:{server.server_port}"
                with urllib.request.urlopen(  # noqa: S310 -- Disposable loopback fixture.
                    address + "/status.json", timeout=3
                ) as response:
                    self.assertEqual(json.load(response)["dns"]["status"], "OK")
                for name in ("credentials.env", "../credentials.env"):
                    with self.assertRaises(urllib.error.HTTPError) as caught:
                        urllib.request.urlopen(address + "/" + name, timeout=3)  # noqa: S310 -- Disposable loopback fixture.
                    self.assertEqual(caught.exception.code, 404)
                path.write_text(json.dumps({"checked_at": time.time() - 181}))
                with self.assertRaises(urllib.error.HTTPError) as caught:
                    urllib.request.urlopen(address + "/status.json", timeout=3)  # noqa: S310 -- Disposable loopback fixture.
                self.assertEqual(caught.exception.code, 503)
            finally:
                server.shutdown()
                server.server_close()
                thread.join()


if __name__ == "__main__":
    unittest.main()
