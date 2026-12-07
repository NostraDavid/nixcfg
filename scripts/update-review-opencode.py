#!/usr/bin/env python3
"""Run the OpenCode update reviewer in a private Linux sandbox."""

import contextlib
import ipaddress
import json
import os
import re
import shlex
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
from collections import defaultdict
from collections.abc import Iterable
from pathlib import Path
from urllib.parse import urlsplit

STORE = Path("/nix/store")
STATE = Path("/review-state")
BIN = Path("/review-bin")
SYSTEM_CONFIG = Path("/etc/opencode")
CA_BUNDLE = "/etc/ssl/certs/ca-bundle.crt"
CREDENTIAL = "NIXCFG_REVIEW_CREDENTIAL"
SHELL = "/review-shell/bash"
SANDBOX_TMP = "/tmp"  # noqa: S108 -- A private tmpfs in both sandboxes.
JSONC_STRING = r'"(?:\\.|[^"\\])*"'
VARIABLE = re.compile(r"\{(env|file):([^{}]+)\}")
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


def validated_url(base: str) -> str:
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
            "The OpenCode provider URL must be HTTPS or loopback HTTP, "
            "without userinfo, query, or fragment."
        ) from None
    return base.rstrip("/")


def jsonc(text: str) -> dict:
    text = re.sub(
        JSONC_STRING + r"|//[^\r\n]*|/\*[\s\S]*?\*/",
        lambda match: match[0] if match[0].startswith('"') else " ",
        text,
    )
    text = re.sub(
        JSONC_STRING + r"|,(?=\s*[}\]])",
        lambda match: match[0] if match[0].startswith('"') else "",
        text,
    )
    document = json.loads(text)
    if not isinstance(document, dict):
        raise ReviewError("The OpenCode configuration must be an object.")
    return document


def resolve_variables(value: object, directory: Path) -> object:
    def replace(match: re.Match[str]) -> str:
        if match[1] == "env":
            return os.environ.get(match[2], "")
        try:
            return (directory / Path(match[2]).expanduser()).read_text().strip()
        except FileNotFoundError:
            return ""

    if isinstance(value, str):
        return VARIABLE.sub(replace, value)
    if isinstance(value, dict):
        return {key: resolve_variables(item, directory) for key, item in value.items()}
    if isinstance(value, list):
        return [resolve_variables(item, directory) for item in value]
    return value


def overlay(base: dict, extra: dict) -> dict:
    return base | {
        key: overlay(base[key], value)
        if isinstance(base.get(key), dict) and isinstance(value, dict)
        else value
        for key, value in extra.items()
    }


def profile_documents() -> tuple[list[tuple[Path, dict]], list[tuple[Path, dict]]]:
    root = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    root = Path(os.environ.get("OPENCODE_CONFIG_DIR") or root / "opencode")
    if not root.is_absolute():
        raise ReviewError("The OpenCode configuration directory must be absolute.")
    names = ("opencode.json", "opencode.jsonc")
    user_files = [root / name for name in names]
    if explicit := os.environ.get("OPENCODE_CONFIG"):
        path = Path(explicit).expanduser()
        if not path.is_absolute():
            raise ReviewError("Use an absolute OPENCODE_CONFIG path for reviews.")
        user_files.append(path)
    user = [
        (path.parent, jsonc(path.read_text())) for path in user_files if path.is_file()
    ]
    if content := os.environ.get("OPENCODE_CONFIG_CONTENT"):
        user.append((root, jsonc(content)))
    system_files = [SYSTEM_CONFIG / name for name in names]
    managed = [
        (path.parent, jsonc(path.read_text()))
        for path in system_files
        if path.is_file()
    ]
    return user, managed


def configured_model(documents: list[tuple[Path, dict]]) -> str:
    model = next(
        (
            resolve_variables(doc["model"], directory)
            for directory, doc in reversed(documents)
            if "model" in doc
        ),
        "",
    )
    if isinstance(model, dict) and all(
        isinstance(model.get(key), str) for key in ("providerID", "model")
    ):
        model = f"{model['providerID']}/{model['model']}"
    if not isinstance(model, str) or not re.fullmatch(
        r"[a-zA-Z0-9][a-zA-Z0-9._-]*/[^\s\x00-\x1f\x7f#{}]+(?:#[\w.-]+)?", model
    ):
        raise ReviewError(
            "Set a default provider/model in your OpenCode configuration."
        )
    return model


def profile_policies(provider: str, documents: list[tuple[Path, dict]]) -> list[dict]:
    policies = []
    for _, doc in documents:
        for policy in doc.get("policies", []):
            if policy["action"] == "integration.use":
                policies.append(policy)
            elif policy["action"] == "provider.use":
                pattern = re.escape(policy["resource"])
                if re.fullmatch(
                    pattern.replace(r"\*", ".*").replace(r"\?", "."), provider
                ):
                    policies.append(policy | {"resource": provider})
    return policies


def profile() -> tuple[str, str, dict, list[dict]]:
    user, managed = profile_documents()
    documents = user + managed
    model = configured_model(documents)
    provider, model_id = model.partition("#")[0].split("/", 1)
    settings = {}
    for directory, doc in documents:
        source = doc.get("providers", {}).get(provider, {})
        selected = {key: value for key, value in source.items() if key != "models"}
        if model_id in source.get("models", {}):
            selected["models"] = {model_id: source["models"][model_id]}
        settings = overlay(settings, resolve_variables(selected, directory))
    for entry in (settings, settings.get("models", {}).get(model_id, {})):
        if entry.get("package") == "aisdk:@ai-sdk/openai-compatible":
            entry["package"] = "@opencode/ai/providers/openai-compatible"
        if (package := entry.get("package")) and not re.fullmatch(
            r"@opencode/ai/providers/[a-z][a-z0-9-]*(?:/[a-z][a-z0-9-]*)?", package
        ):
            raise ReviewError(
                "OpenCode review only supports bundled provider runtimes."
            )
        if base_url := entry.get("settings", {}).get("baseURL"):
            entry["settings"]["baseURL"] = validated_url(base_url)
    return (
        model,
        provider,
        settings,
        profile_policies(provider, [*reversed(user), *managed]),
    )


def review_credential(database: Path, provider: str) -> dict | None:
    if not database.is_file():
        return None
    # OpenCode 2.4 credential ordering. Read only the chosen integration without
    # starting the user's server/plugins or exposing its DB to the reviewer.
    try:
        with contextlib.closing(
            sqlite3.connect(database.as_uri() + "?mode=ro", uri=True)
        ) as connection:
            row = connection.execute(
                """
                SELECT id, label, value FROM credential WHERE integration_id = ?
                ORDER BY active DESC, time_created DESC, id DESC LIMIT 1
                """,
                (provider,),
            ).fetchone()
    except sqlite3.Error:
        raise ReviewError("Could not read the OpenCode credential store.") from None
    if row is None:
        return None
    account_id, label, raw = row
    value = json.loads(raw)
    if (
        provider == "openai"
        and value["type"] == "oauth"
        and value.get("methodID")
        in {"chatgpt-token-sharing", "chatgpt-browser", "chatgpt-headless"}
    ):
        if value["expires"] and value["expires"] <= time.time() * 1000 + 60_000:
            raise ReviewError("OpenCode's sign-in has expired. Reconnect in OpenCode.")
        # The normal OpenCode process owns the refresh token and its rotation.
        value |= {"refresh": "", "expires": 0}
    elif value["type"] != "key":
        raise ReviewError("This OpenCode sign-in method cannot be reused in reviews.")
    return {
        "id": account_id,
        "label": label,
        "integrationID": provider,
        "active": True,
        "value": value,
    }


def stored_credential(opencode: str, provider: str) -> dict | None:
    result = subprocess.run(  # noqa: S603 -- The store CLI only resolves a path.
        [opencode, "debug", "paths", "db"],
        cwd="/",
        capture_output=True,
        text=True,
        timeout=15,
        check=False,
    )
    location = result.stdout.strip()
    if result.returncode or (
        location != ":memory:" and not Path(location).is_absolute()
    ):
        raise ReviewError("Could not locate the OpenCode credential store.")
    if location == ":memory:":
        return None
    return review_credential(Path(location), provider)


def provider_auth(
    opencode: str, provider: str, settings: dict, model_id: str
) -> tuple[dict | None, list[str]]:
    options = settings.setdefault("settings", {})
    model_options = settings.get("models", {}).get(model_id, {}).get("settings", {})
    credential = stored_credential(opencode, provider)
    if credential:
        value = credential["value"]
        secret = value["access"] if value["type"] == "oauth" else value["key"]
        if not secret:
            raise ReviewError("The active OpenCode sign-in has no usable credential.")
        if value["type"] == "oauth" and (
            options.get("baseURL") or model_options.get("baseURL")
        ):
            raise ReviewError(
                "ChatGPT sign-in cannot be reused with a custom API URL. "
                "Use that provider's OpenCode API key instead."
            )
        for configured in (options, model_options):
            for name in ("apiKey", "accessToken", "authToken"):
                configured.pop(name, None)
        return credential, [secret]
    key = model_options.get("apiKey") or options.get("apiKey")
    if key:
        return None, [key]
    default_env = provider.upper().replace("-", "_") + "_API_KEY"
    for name in settings.get("env", [default_env]):
        if key := os.environ.get(name):
            options["apiKey"] = key
            return None, [key]
    return None, []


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


def config(model: str, provider: str, settings: dict, policies: list[dict]) -> dict:
    # Native file tools share the outer process's filesystem; all model-directed
    # file access goes through the nested shell instead.
    return {
        "model": model,
        "small_model": model,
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
            {"action": "provider.use", "resource": provider, "effect": "allow"},
            *policies,
            {"action": "tool.use", "resource": "*", "effect": "deny"},
            {"action": "tool.use", "resource": "shell:*", "effect": "allow"},
            {"action": "mcp.use", "resource": "*", "effect": "deny"},
            {"action": "skill.use", "resource": "*", "effect": "deny"},
            {"action": "plugin.use", "resource": "*", "effect": "deny"},
        ],
        "providers": {provider: settings} if settings else {},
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
                if status == 126:
                    raise ReviewError(
                        "The isolated OpenCode sign-in could not be loaded."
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
    command += [
        "--proc",
        "/proc",
        "--bind",
        str(private / "state"),
        str(STATE),
        "--tmpfs",
        str(STATE / "data"),
    ]
    command += ["--ro-bind", str(private / "shell"), str(Path(SHELL).parent)]
    for path in (CA_BUNDLE, "/etc/resolv.conf", "/etc/hosts", "/etc/nsswitch.conf"):
        command.extend(("--ro-bind-try", path, path))
    # Require a working nested sandbox before the agent can contact the provider.
    command += ["--chdir", str(work), "--", tools["bash"], "-p", "-c"]
    command += [
        f"""
        "$1" -c : </dev/null || exit 125
        shift
        if [[ -n "${{{CREDENTIAL}:-}}" ]]; then
            credential="${{{CREDENTIAL}}}"
            unset {CREDENTIAL}
            printf '%s\\n' "$credential" |
                "$1" auth import --standalone >/dev/null 2>&1 || exit 126
            unset credential
        fi
        exec "$@" """,
        "review",
        SHELL,
        tools["opencode"],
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
    model, provider, settings, policies = profile()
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
        command = sandbox_command(private, work)
        credential, secrets = provider_auth(
            command[-1], provider, settings, model.partition("#")[0].split("/", 1)[1]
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
            "OPENCODE_CONFIG_CONTENT": json.dumps(
                config(model, provider, settings, policies)
            ),
            "OPENCODE_DISABLE_PROJECT_CONFIG": "1",
            "OPENCODE_DISABLE_CLAUDE_CODE": "1",
            "OPENCODE_DISABLE_FILEWATCHER": "1",
            "OPENCODE_DISABLE_FREE_MODELS": "1",
            "OPENCODE_DISABLE_MODELS_FETCH": "1",
            "OPENCODE_DISABLE_AUTOUPDATE": "1",
            "OPENCODE_PTY_SOCKET_DIR": str(STATE / "runtime"),
        }
        if credential:
            environment[CREDENTIAL] = json.dumps([credential])
        print("OpenCode: starting isolated review.", flush=True)
        result = run(
            [*command, "run", "--standalone", "--format", "json", "--model", model],
            environment,
            prompt,
        )
        if any(secret in result["summary"] for secret in secrets):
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
    except (
        OSError,
        ValueError,
        KeyError,
        TypeError,
        AttributeError,
        subprocess.SubprocessError,
    ):
        raise SystemExit(
            "OpenCode review failed to launch or returned malformed output."
        ) from None
