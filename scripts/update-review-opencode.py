#!/usr/bin/env python3
"""Run the OpenCode update reviewer in a private Linux sandbox."""

import ipaddress
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from collections import defaultdict
from collections.abc import Iterable
from pathlib import Path
from urllib.parse import urlsplit

STORE = Path("/nix/store")
STATE = Path("/review-state")
BIN = Path("/review-bin")
CA_BUNDLE = "/etc/ssl/certs/ca-bundle.crt"
KEY = "NIXCFG_OPENCODE_API_KEY"
MODEL = "update-review/reviewer"
SHELL = "/review-shell/bash"
SANDBOX_TMP = "/tmp"  # noqa: S108 -- A private tmpfs in both sandboxes.
PROGRESS = {
    "step_start": "reviewing.",
    "tool_use": "shell step finished.",
    "retry": "waiting for the review to continue.",
    "background_wait": "waiting for the review to continue.",
}
TOOLS = (
    "awk",
    "cat",
    "cmp",
    "cp",
    "cut",
    "diff",
    "dirname",
    "env",
    "file",
    "find",
    "git",
    "grep",
    "head",
    "just",
    "ln",
    "ls",
    "mkdir",
    "mktemp",
    "mv",
    "nix",
    "nix-instantiate",
    "nixfmt",
    "printf",
    "python3",
    "readlink",
    "realpath",
    "rg",
    "rm",
    "sed",
    "shfmt",
    "shellcheck",
    "sort",
    "stat",
    "tail",
    "tee",
    "touch",
    "tr",
    "true",
    "uniq",
    "wc",
    "xargs",
)


class ReviewError(Exception):
    """An error safe to show without including provider or model output."""


def provider_settings() -> tuple[str, str]:
    base = os.environ.get("NIXCFG_OPENCODE_BASE_URL", "")
    try:
        endpoint = urlsplit(base)
        host = endpoint.hostname
        if (
            not host
            or not base.isascii()
            or re.search(r"[\x00-\x20\x7f\\?#{}@]", base)
            or not re.fullmatch(
                r"(\[[a-fA-F0-9:.]+\]|[a-zA-Z0-9.-]+)(:\d+)?", endpoint.netloc
            )
        ):
            raise ValueError
        if endpoint.port == 0 or endpoint.scheme not in ("http", "https"):
            raise ValueError
        if endpoint.scheme == "http":
            if host == "localhost":
                base = endpoint._replace(
                    netloc=f"127.0.0.1:{endpoint.port or 80}"
                ).geturl()
            elif not ipaddress.ip_address(host).is_loopback:
                raise ValueError
    except ValueError:
        raise ReviewError(
            "NIXCFG_OPENCODE_BASE_URL must be HTTPS or loopback HTTP, "
            "without userinfo, query, or fragment."
        ) from None

    model = os.environ.get("NIXCFG_OPENCODE_MODEL", "")
    if not model or re.search(r"[\s\x00-\x1f\x7f{}]", model):
        raise ReviewError("Set NIXCFG_OPENCODE_MODEL to the provider's model ID.")
    return base.rstrip("/"), model


def executable(name: str) -> str:
    path = shutil.which(name)
    if path:
        resolved = Path(path).resolve()
        if resolved.is_relative_to(STORE):
            return str(resolved)
    return ""


def mounts(work: Path, tool_dir: Path, shell: str) -> list[str]:
    options = [
        "--die-with-parent",
        "--new-session",
        "--dev",
        "/dev",
        "--tmpfs",
        SANDBOX_TMP,
    ]
    for mode, source, dest in (
        ("--ro-bind", STORE, STORE),
        ("--bind", work, work),
        ("--ro-bind", work / ".git", work / ".git"),
        ("--ro-bind", tool_dir, BIN),
        ("--symlink", BIN / "env", "/usr/bin/env"),
        ("--symlink", shell, "/bin/sh"),
    ):
        options.extend((mode, str(source), str(dest)))
    return options


def write_shell(wrapper: Path, work: Path, bwrap: str, bash: str) -> None:
    environment = {
        "HOME": "/shell-home",
        "PATH": str(BIN),
        "TMPDIR": SANDBOX_TMP,
        "LANG": "C.UTF-8",
        "GIT_OPTIONAL_LOCKS": "0",
        "NIXCFG_OPENCODE_REVIEW": "0",
    }
    command = [
        bwrap,
        "--unshare-all",
        "--unshare-user",
        "--unshare-net",
        "--unshare-pid",
        "--proc",
        "/proc",
        "--disable-userns",
        *mounts(work, BIN, bash),
        "--clearenv",
        "--dir",
        "/shell-home",
    ]
    for name, value in environment.items():
        command.extend(("--setenv", name, value))
    # Preserve OpenCode's requested working directory only if it is inside the clone.
    wrapper.write_text(
        f"#!{bash} -p\n"
        "directory=$(pwd -P) || exit 126\n"
        f'case "$directory" in {shlex.quote(str(work))}|{shlex.quote(str(work))}/*) ;;\n'
        "*) exit 126 ;;\nesac\n"
        # Clear credentials before starting even the inner PID namespace's init.
        f'exec {BIN / "env"} -i {shlex.join(command)} --chdir "$directory" -- {shlex.quote(bash)} "$@"\n'
    )
    wrapper.chmod(0o500)


def config(base: str, model: str, key: str | None) -> dict:
    # Native file tools share the outer process's filesystem; all model-directed
    # file access goes through the nested shell instead.
    settings = {"baseURL": base, "transport": "http"}
    if key:
        settings["apiKey"] = f"{{env:{KEY}}}"
    return {
        "model": MODEL,
        "small_model": MODEL,
        "shell": SHELL,
        "update": "disable",
        "snapshots": False,
        "formatter": False,
        "lsp": False,
        "permissions": [
            {"action": "*", "resource": "*", "effect": "deny"},
            {"action": "shell", "resource": "*", "effect": "allow"},
        ],
        "policies": [
            {"action": "provider.use", "resource": "*", "effect": "deny"},
            {"action": "provider.use", "resource": "update-review", "effect": "allow"},
            {"action": "tool.use", "resource": "*", "effect": "deny"},
            {"action": "tool.use", "resource": "shell:*", "effect": "allow"},
            {"action": "mcp.use", "resource": "*", "effect": "deny"},
            {"action": "skill.use", "resource": "*", "effect": "deny"},
            {"action": "plugin.use", "resource": "*", "effect": "deny"},
        ],
        "providers": {
            "update-review": {
                "package": "@opencode/ai/providers/openai/responses",
                "settings": settings,
                "models": {
                    "reviewer": {"modelID": model, "capabilities": {"tools": True}}
                },
            }
        },
    }


def report_json(text: str) -> dict[str, str]:
    def unique_fields(pairs: list[tuple[str, object]]) -> dict[str, object]:
        fields = dict(pairs)
        if len(fields) != len(pairs):
            raise ReviewError("OpenCode returned duplicate report fields.")
        return fields

    result = json.loads(text, object_pairs_hook=unique_fields)
    if (
        not isinstance(result, dict)
        or result.keys() != {"outcome", "summary"}
        or result["outcome"] not in ("clean", "fixed", "unresolved")
        or not isinstance(result["summary"], str)
    ):
        raise ReviewError("OpenCode returned a report with an invalid schema.")
    summary = result["summary"]
    if (
        not summary.strip()
        or len(summary) > 4096
        or not summary.replace("\n", "").replace("\t", "").isprintable()
    ):
        raise ReviewError("OpenCode returned an empty, oversized, or unsafe summary.")
    return result


def run(command: list[str], environment: dict[str, str], prompt: str) -> dict[str, str]:
    # Use a file so input cannot deadlock against the live JSONL output pipe.
    with tempfile.TemporaryFile() as message:
        message.write(prompt.encode())
        message.seek(0)
        with subprocess.Popen(  # noqa: S603 -- Fixed sandbox argv and store executables.
            command,
            env=environment,
            stdin=message,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            encoding="utf-8",
        ) as reviewer:
            if reviewer.stdout is None:
                raise ReviewError("Could not open the OpenCode review output pipe.")
            try:
                result = assistant_report(reviewer.stdout)
                status = reviewer.wait()
                if status == 125:
                    raise ReviewError(
                        "The nested OpenCode shell sandbox could not start."
                    )
                if status != 0:
                    raise ReviewError("OpenCode failed to complete the review.")
            finally:
                if reviewer.poll() is None:
                    reviewer.kill()
    if result is None:
        raise ReviewError("OpenCode did not complete a final assistant report.")
    return report_json(result)


def assistant_report(lines: Iterable[str]) -> str | None:
    text: dict[str, list[str]] = defaultdict(list)
    last_message = None
    finished = None
    for line in lines:
        event = json.loads(line)
        kind = event["type"]
        if not isinstance(kind, str):
            raise ReviewError("OpenCode returned a malformed review event.")
        if progress := PROGRESS.get(kind):
            print(f"OpenCode: {progress}", flush=True)
        if kind == "error":
            raise ReviewError("OpenCode reported a review error.")
        if kind == "step_start":
            last_message = event["part"]["messageID"]
            finished = None
        elif kind == "text":
            # OpenCode emits the new suffix when it reconciles a text part.
            part = event["part"]
            text[part["messageID"]].append(part["text"])
        elif kind == "step_finish":
            part = event["part"]
            if part["messageID"] == last_message:
                finished = last_message if part["reason"] == "stop" else None
    if finished is None or not text[finished]:
        return None
    return "".join(text[finished])


def sandbox_command(private: Path, work: Path) -> list[str]:
    tools = {name: executable(name) for name in ("bwrap", "bash", "opencode", *TOOLS)}
    for name in ("bwrap", "bash", "opencode", "env", "git"):
        if not tools[name]:
            raise ReviewError(f"OpenCode review requires {name} from the Nix store.")
    for name in ("bin", "shell"):
        (private / name).mkdir()
    # Individual symlinks keep user and system profile directories unmounted.
    for name in ("bash", *TOOLS):
        if path := tools[name]:
            (private / "bin" / name).symlink_to(path)
    write_shell(private / "shell" / "bash", work, tools["bwrap"], tools["bash"])
    command = [tools["bwrap"], "--unshare-all", "--unshare-user", "--share-net"]
    command.extend(mounts(work, private / "bin", SHELL))
    command += ["--proc", "/proc", "--bind", str(private / "state"), str(STATE)]
    command += ["--ro-bind", str(private / "shell"), str(Path(SHELL).parent)]
    for path in (CA_BUNDLE, "/etc/resolv.conf", "/etc/hosts", "/etc/nsswitch.conf"):
        command.extend(("--ro-bind-try", path, path))
    # Require a working nested sandbox before the agent can contact the provider.
    command += ["--chdir", str(work), "--", tools["bash"], "-p", "-c"]
    command += ['"$1" -c : </dev/null || exit 125; shift; exec "$@"', "review", SHELL]
    command += [
        tools["opencode"],
        "run",
        "--standalone",
        "--format",
        "json",
        "--model",
        MODEL,
    ]
    return command


def review(job: Path) -> None:
    work = job / "work"
    git = work / ".git"
    if (
        Path.cwd() != work
        or git.is_symlink()
        or not git.is_dir()
        or work.is_relative_to(STORE)
    ):
        raise ReviewError("OpenCode review must run in the temporary cloned job/work.")
    if sys.platform != "linux":
        raise ReviewError("OpenCode review requires Linux and bubblewrap.")
    base, model = provider_settings()
    key = os.environ.get(KEY)
    if (job / "review.json").exists():
        raise ReviewError("The OpenCode review job already has a report.")
    prompt = sys.stdin.read()
    if not prompt.strip():
        raise ReviewError("The OpenCode review prompt is empty.")
    prompt += (
        "\n\nUse the shell tool for reading and editing this temporary checkout. "
        'Return only a JSON object, with exactly the keys "outcome" '
        '("clean", "fixed", or "unresolved") and "summary" (a string).'
    )
    with tempfile.TemporaryDirectory(prefix=".opencode-", dir=job) as temporary:
        private = Path(temporary)
        for name in ("home", "config", "data", "cache", "state", "runtime", "tmp"):
            (private / "state" / name).mkdir(mode=0o700, parents=True)
        (private / "state" / "opencode.json").write_text(
            json.dumps(config(base, model, key))
        )
        environment = {
            "HOME": str(STATE / "home"),
            "XDG_CONFIG_HOME": str(STATE / "config"),
            "XDG_DATA_HOME": str(STATE / "data"),
            "XDG_CACHE_HOME": str(STATE / "cache"),
            "XDG_STATE_HOME": str(STATE / "state"),
            "XDG_RUNTIME_DIR": str(STATE / "runtime"),
            "TMPDIR": str(STATE / "tmp"),
            "PATH": f"{Path(SHELL).parent}:{BIN}",
            "LANG": "C.UTF-8",
            "SHELL": SHELL,
            "SSL_CERT_FILE": CA_BUNDLE,
            "GIT_OPTIONAL_LOCKS": "0",
            "OPENCODE_CONFIG": str(STATE / "opencode.json"),
            "OPENCODE_DISABLE_PROJECT_CONFIG": "1",
            "OPENCODE_DISABLE_CLAUDE_CODE": "1",
            "OPENCODE_DISABLE_FILEWATCHER": "1",
            "OPENCODE_DISABLE_FREE_MODELS": "1",
            "OPENCODE_DISABLE_MODELS_FETCH": "1",
            "OPENCODE_DISABLE_AUTOUPDATE": "1",
            "OPENCODE_PTY_SOCKET_DIR": str(STATE / "runtime"),
        }
        if key:
            environment[KEY] = key
        command = sandbox_command(private, work)
        print("OpenCode: starting isolated review.", flush=True)
        result = run(command, environment, prompt)
        if key and key in result["summary"]:
            raise ReviewError(
                "OpenCode returned a report containing the provider credential."
            )
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=job, delete=False
    ) as pending:
        report = Path(pending.name)
        try:
            json.dump(result, pending, ensure_ascii=False)
            pending.write("\n")
            pending.close()
            report.replace(job / "review.json")
        finally:
            report.unlink(missing_ok=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: update-review-opencode.py <job_dir>")
    try:
        review(Path(sys.argv[1]).resolve())
    except ReviewError as error:
        raise SystemExit(str(error)) from None
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        raise SystemExit(
            "OpenCode review failed to launch or returned malformed output."
        ) from None
