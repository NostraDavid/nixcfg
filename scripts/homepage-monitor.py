#!/usr/bin/env python3
"""Publish bounded health summaries and load Homepage's own OpenBao secrets."""

import argparse
import contextlib
import datetime as dt
import hashlib
import http.server
import json
import math
import queue
import re
import signal
import socket
import ssl
import subprocess
import sys
import threading
import time
from collections.abc import Iterator
from pathlib import Path

from openbao import (
    NEXTCLOUD_NETWORK,
    Bao,
    atomic,
    login,
    private_bytes,
    private_json,
    run,
)

STATE = Path("/var/lib/homepage-monitor")
RUNTIME = Path("/run/homepage-monitor")
DASHBOARD = "homepage-dashboard.service"
CERTIFICATE_SECONDS = 23
DNS_SECONDS = 3
OPENBAO_SECONDS = 18
REVOKE_SECONDS = 4
SYSTEMCTL_SECONDS = 2
SERVICES = ("forgejo-reader", "proxmox-reader")
HEADLAMP_NETWORK = Path(__file__).resolve().parents[1] / "infra/network/headlamp.json"
SITES = {
    "home": "home.powerlan.empire",
    "proxmox": "proxmox.powerlan.empire",
    "pihole": "pihole.powerlan.empire",
    "freeipa": "ldap.powerlan.empire",
    "forgejo": "forgejo.powerlan.empire",
    "openbao": "openbao.powerlan.empire",
    "homeassistant": "homeassistant.powerlan.empire",
    "certs": "certs.powerlan.empire",
    "k3s-poc": "poc.apps.powerlan.empire",
    "ctb": "ctb.apps.powerlan.empire",
    "huishoudboekje": "huishoudboekje.apps.powerlan.empire",
    "recepten": "recepten.apps.powerlan.empire",
}


def fresh(value: object, maximum: int, now: float) -> bool:
    return (
        type(value) in (int, float)
        and math.isfinite(value)
        and -30 <= now - value <= maximum
    )


def certificate(item: tuple[str, str]) -> tuple[str, dict]:
    name, host = item
    try:
        with (
            socket.create_connection((host, 443), timeout=5) as raw,
            ssl.create_default_context().wrap_socket(raw, server_hostname=host) as conn,
        ):
            cert = conn.getpeercert()
        expires = ssl.cert_time_to_seconds(cert["notAfter"])
        days = math.floor((expires - time.time()) / 86400)
        return name, {"status": "OK" if days >= 30 else "Vernieuwen", "days": days}
    except (OSError, ValueError):
        return name, {"status": "Fout", "days": "?"}


def certificates(sites: dict[str, str]) -> dict:
    items = iter(sites.items())
    completed = queue.Queue()
    deadline = time.monotonic() + CERTIFICATE_SECONDS

    def probe() -> None:
        for item in items:
            if time.monotonic() >= deadline:
                break
            completed.put(certificate(item))

    result = {name: {"status": "Fout", "days": "?"} for name in sites}
    # A stalled resolver must not hold up the collector or its shutdown.
    for _ in range(4):
        threading.Thread(target=probe, daemon=True).start()
    for _ in sites:
        try:
            name, value = completed.get(timeout=max(0, deadline - time.monotonic()))
        except queue.Empty:
            break
        result[name] = value
    return result


class OpenBaoDeadlineError(Exception):
    """The wall-clock budget expired, even if a socket was still making progress."""


def expire_openbao(*_: object) -> None:
    raise OpenBaoDeadlineError


@contextlib.contextmanager
def openbao_deadline(seconds: float) -> Iterator[None]:
    previous = signal.signal(signal.SIGALRM, expire_openbao)
    try:
        signal.setitimer(signal.ITIMER_REAL, seconds)
        yield
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, previous)


def environment(proxmox: dict, pihole: dict) -> bytes:
    values = {
        "HOMEPAGE_VAR_PROXMOX_USER": proxmox["username"],
        "HOMEPAGE_VAR_PROXMOX_TOKEN": proxmox["password"],
        "HOMEPAGE_VAR_PIHOLE_KEY": pihole["password"],
    }
    if values["HOMEPAGE_VAR_PROXMOX_USER"] != "homepage@pve!dashboard":
        raise ValueError("Unexpected Proxmox monitoring identity")
    if not all(
        isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9@!_+=./:-]{8,256}", value)
        for value in values.values()
    ):
        raise ValueError("Unsafe or empty Homepage credential")
    return "".join(f"{name}={value}\n" for name, value in values.items()).encode()


def rotation(client: Bao) -> tuple[dict, dict]:
    confirmations, rotations = [], []
    for service in SERVICES:
        status = client.request(f"status/data/{service}")["data"]["data"]
        role = client.request(f"ldap/static-role/{service}")["data"]
        confirmations.append(status["applied_at"])
        stamp = role.get("last_vault_rotation") or role.get("last_rotation")
        parsed = dt.datetime.fromisoformat(stamp)
        if parsed.tzinfo is None:
            raise ValueError("Rotation time must include its timezone")
        rotations.append(parsed.timestamp())
    now = time.time()
    ldap = {
        "status": "OK" if all(fresh(t, 300, now) for t in confirmations) else "Fout"
    }
    rotate = {
        "status": "OK" if all(fresh(t, 90000, now) for t in rotations) else "Fout"
    }
    for result, times in ((ldap, confirmations), (rotate, rotations)):
        result["last"] = dt.datetime.fromtimestamp(min(times), dt.UTC).isoformat()
    return ldap, rotate


def backup(data: dict, now: float) -> dict:
    stamp, last = data.get("checked_at"), data.get("last_success")
    healthy = (
        fresh(stamp, 900, now)
        and fresh(last, 7200, now)
        and data.get("result") == "success"
    )
    return {
        "status": "OK" if healthy else "Fout",
        "last": dt.datetime.fromtimestamp(last, dt.UTC).isoformat()
        if type(last) in (int, float) and math.isfinite(last) and 0 < last <= now + 30
        else None,
    }


def dashboard_state() -> tuple[str, str, bool]:
    output = run(
        [
            "systemctl",
            "show",
            "--all",
            "--property=ActiveState,InvocationID,Job",
            DASHBOARD,
        ],
        timeout=SYSTEMCTL_SECONDS,
    )
    fields = dict(line.split("=", 1) for line in output.decode().splitlines())
    state, invocation = fields["ActiveState"], fields["InvocationID"]
    if state == "active" and (
        not re.fullmatch(r"[a-f0-9]{32}", invocation) or not invocation.strip("0")
    ):
        raise ValueError("Missing active Dashboard invocation ID")
    changing = bool(int(fields["Job"] or "0")) or state not in {
        "active",
        "failed",
        "inactive",
    }
    return state, invocation, changing


def apply_credentials(client: Bao) -> bool:
    proxmox = client.request("services/data/homepage/proxmox")["data"]["data"]
    pihole = client.request("services/data/homepage/pihole")["data"]["data"]
    content = environment(proxmox, pihole)
    target = RUNTIME / "credentials.env"
    applied = RUNTIME / "credentials.applied"
    pending = RUNTIME / "credentials.pending"
    fingerprint = hashlib.sha256(content).hexdigest()
    try:
        current = private_bytes(target)
    except FileNotFoundError:
        current = None
    try:
        confirmed = private_bytes(applied)
    except FileNotFoundError:
        confirmed = None
    if current == content and confirmed == fingerprint.encode():
        return True
    state, invocation, changing = dashboard_state()
    if changing:
        return False
    if current != content:
        # A previous invocation must never acknowledge a different environment.
        applied.unlink(missing_ok=True)
        pending.unlink(missing_ok=True)
        atomic(target, content)
        state, invocation, changing = dashboard_state()
        if changing:
            return False
    return reconcile_restart(state, invocation, fingerprint, applied, pending)


def reconcile_restart(
    state: str, invocation: str, fingerprint: str, applied: Path, pending: Path
) -> bool:
    attempt = {"fingerprint": fingerprint, "invocation": invocation}
    try:
        previous = private_json(pending)
    except FileNotFoundError:
        previous = {}
    previous_invocation = previous.get("invocation")
    if (
        state == "active"
        and previous.get("fingerprint") == fingerprint
        and isinstance(previous_invocation, str)
        and previous_invocation != invocation
    ):
        atomic(applied, fingerprint.encode())
        pending.unlink(missing_ok=True)
        return True
    if attempt != previous:
        # Store the baseline before PID 1 can accept a restart.
        atomic(pending, json.dumps(attempt).encode())
    if state != "inactive":
        verb = "restart" if state == "failed" else "try-restart"
        run(
            ["systemctl", verb, "--no-block", "--job-mode=fail", DASHBOARD],
            timeout=SYSTEMCTL_SECONDS,
        )
    return False


def collect_openbao(result: dict) -> None:
    client = None
    try:
        try:
            with openbao_deadline(OPENBAO_SECONDS):
                client = Bao("https://192.168.2.112")
                login(client, private_json(STATE / "approle.json"))
                try:
                    result["ldap"], result["rotation"] = rotation(client)
                except (
                    OSError,
                    ValueError,
                    KeyError,
                    TypeError,
                    AttributeError,
                    OverflowError,
                    RuntimeError,
                ):
                    print("OpenBao rotation monitoring unavailable", file=sys.stderr)
                try:
                    if apply_credentials(client):
                        result["credentials"]["status"] = "OK"
                except (
                    OSError,
                    ValueError,
                    KeyError,
                    TypeError,
                    RuntimeError,
                    subprocess.TimeoutExpired,
                ):
                    print(
                        "Homepage credentials could not be confirmed",
                        file=sys.stderr,
                    )
        finally:
            if client is not None and client.token:
                # Reserve time for revocation even when the work deadline expires.
                with openbao_deadline(REVOKE_SECONDS):
                    client.request("auth/token/revoke-self", {})
    except (
        OSError,
        ValueError,
        KeyError,
        TypeError,
        AttributeError,
        OverflowError,
        RuntimeError,
        OpenBaoDeadlineError,
    ):
        print(
            "OpenBao monitoring or token revocation incomplete; no secret response logged",
            file=sys.stderr,
        )


def collect(nextcloud_network: Path, headlamp_network: Path = HEADLAMP_NETWORK) -> None:
    now = time.time()
    RUNTIME.mkdir(mode=0o755, exist_ok=True)
    result = {
        "checked_at": now,
        "ldap": {"status": "Onbekend", "last": None},
        "rotation": {"status": "Onbekend", "last": None},
        "credentials": {"status": "Fout"},
    }
    sites = SITES | {
        "k3s": json.loads(headlamp_network.read_text())["hostName"],
        "nextcloud": json.loads(nextcloud_network.read_text())["hostName"],
    }
    result["certificates"] = certificates(sites)
    try:
        answer = (
            run(
                [
                    "dig",
                    "+time=2",
                    "+tries=1",
                    "+short",
                    "@192.168.2.102",
                    "home.powerlan.empire",
                    "A",
                ],
                timeout=DNS_SECONDS,
            )
            .decode()
            .splitlines()
        )
        result["dns"] = {"status": "OK" if answer == ["192.168.2.111"] else "Fout"}
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired):
        result["dns"] = {"status": "Fout"}
    try:
        result["backup"] = backup(
            private_json(STATE / "offhost-backup.json"), time.time()
        )
    except (OSError, ValueError, TypeError, OverflowError):
        result["backup"] = {"status": "Onbekend", "last": None}
    collect_openbao(result)
    atomic(RUNTIME / "status.json", json.dumps(result).encode(), mode=0o644)


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        if self.path != "/status.json":
            self.send_error(404)
            return
        try:
            content = (RUNTIME / "status.json").read_bytes()
            if not fresh(json.loads(content)["checked_at"], 180, time.time()):
                raise ValueError("Stale monitoring")
        except (OSError, ValueError, KeyError, TypeError):
            self.send_error(503, "Monitoring unavailable or stale")
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, *_: object) -> None:
        pass


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["collect", "serve", "receive-backup"])
    parser.add_argument("--nextcloud-network", type=Path, default=NEXTCLOUD_NETWORK)
    parser.add_argument("--headlamp-network", type=Path, default=HEADLAMP_NETWORK)
    args = parser.parse_args()
    if args.command == "serve":
        http.server.ThreadingHTTPServer(("127.0.0.1", 3001), Handler).serve_forever()
    elif args.command == "receive-backup":
        content = sys.stdin.buffer.read(4097)
        if len(content) > 4096:
            raise ValueError("Backup report exceeds limit")
        data = json.loads(content)
        if set(data) != {"checked_at", "last_success", "result"} or not fresh(
            data["checked_at"], 60, time.time()
        ):
            raise ValueError("Unexpected backup report")
        backup(data, time.time())
        STATE.mkdir(mode=0o700, exist_ok=True)
        atomic(STATE / "offhost-backup.json", json.dumps(data).encode())
    else:
        collect(args.nextcloud_network, args.headlamp_network)


if __name__ == "__main__":
    with contextlib.suppress(KeyboardInterrupt):
        main()
