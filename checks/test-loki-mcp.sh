#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
nix eval --impure --json --file "$root/checks/loki-mcp.nix" checks
nix eval --impure --json --file "$root/checks/loki-mcp.nix" servers >"$tmp/servers.json"
nix eval --impure --json --file "$root/checks/loki-mcp.nix" fixtureServers >"$tmp/fixture-servers.json"
# One Nix process per attribute re-evaluated the whole flake each time.
nix build --impure --file "$root/checks/loki-mcp.nix" \
    python clientWrappers realCodex realOpenCode wodanLaunchers testCodebaseMemory \
    --no-link --print-out-paths >"$tmp/built.txt"
mapfile -t built <"$tmp/built.txt"
python=${built[0]}
wrappers=${built[1]}
real_codex=${built[2]}
real_opencode="${built[3]}/bin/opencode"
native_launchers=${built[4]}
# Keep Sway's Unix socket path short and test the packaged commands in isolation.
mkdir -m 700 "$tmp/runtime"
env -i HOME="$tmp" XDG_DATA_HOME="$tmp" XDG_RUNTIME_DIR="$tmp/runtime" PATH=/nonexistent \
    "$native_launchers/wayland-mcp" --portal call sandbox_start >"$tmp/sandbox.json"
jq -e '.kind == "sandbox" and .compositor.headless' "$tmp/sandbox.json" >/dev/null

# Exercise the actual launcher exports without starting the browser runtime.
grep -q '^exec ' "$native_launchers/codex-mcp-node-repl"
sed '/^exec /,$d' "$native_launchers/codex-mcp-node-repl" >"$tmp/node-repl-env"
cat >>"$tmp/node-repl-env" <<'SHELL'
printf '%s\n' "$NODE_REPL_INSTRUCTIONS_USE_CASE_BROWSER" "$NODE_REPL_INSTRUCTIONS_USE_CASE_CHROME"
SHELL
defaults=$(env -u NODE_REPL_INSTRUCTIONS_USE_CASE_BROWSER -u NODE_REPL_INSTRUCTIONS_USE_CASE_CHROME bash "$tmp/node-repl-env")
[[ $defaults == *"Control the in-app browser"* && $defaults == *"Control the Chrome browser"* ]]
empty=$(NODE_REPL_INSTRUCTIONS_USE_CASE_BROWSER='' NODE_REPL_INSTRUCTIONS_USE_CASE_CHROME='' bash "$tmp/node-repl-env")
[[ -z $empty ]]
custom=$(NODE_REPL_INSTRUCTIONS_USE_CASE_BROWSER='custom browser' NODE_REPL_INSTRUCTIONS_USE_CASE_CHROME='custom chrome' bash "$tmp/node-repl-env")
[[ $custom == $'custom browser\ncustom chrome' ]]
"$python/bin/python" - "$root" "$tmp" "$wrappers" "$real_codex" "$real_opencode" <<'PYTHON'
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tomllib

root, tmp, wrappers, real_codex, real_opencode = map(Path, sys.argv[1:])
source_config = (root / "dotfiles/codex-0.140.0/.codex/config.toml").read_text()
settings = tomllib.loads(source_config)
# Codex rewrites this disabled launcher when the ChatGPT desktop app starts.
cua = settings["mcp_servers"].get("cua_repl", {})
command = cua.get("command", "")
if cua.get("enabled") is False and re.fullmatch(r"/nix/store/[a-z0-9]{32}-chatgpt-[^/]+/lib/chatgpt/ChatGPT", command):
    source_config = source_config.replace(command, "", 1)
assert "/nix/store/" not in source_config, "Keep Codex's Nix store paths in ~/.local/bin wrappers."
graph = settings["mcp_servers"]["codebase-memory"]
assert graph["command"] == "/bin/sh"
assert graph["args"] == ["-c", 'exec "$HOME/.local/bin/mcp-codebase-memory" "$@"', "codebase-memory"]
t3 = json.loads((root / "dotfiles/t3code-0.1.6/.t3/userdata/settings.json").read_text())
t3_graph = t3["mcpServers"]["codebase-memory"]
assert t3_graph["enabled"] and t3_graph["transport"]["type"] == "stdio"
assert t3_graph["transport"]["command"] == graph["command"]
assert t3_graph["transport"]["args"] == graph["args"]
assert settings["approval_policy"] == "on-request"
assert settings["approvals_reviewer"] == "auto_review"
assert settings["default_permissions"] == "routine"
profile = settings["permissions"]["routine"]
assert profile["extends"] == ":workspace"
assert profile["network"]["enabled"] is False
assert profile["filesystem"]["~/.ssh"] == "deny"
for name in ("node_repl", "playwright", "chrome-devtools", "wayland", "dbhub"):
    assert settings["mcp_servers"][name]["enabled"] is False
hex_server = settings["mcp_servers"]["hex"]
assert hex_server["enabled"] is False
assert hex_server["default_tools_approval_mode"] == "prompt"
assert hex_server["command"] == "/bin/sh"
assert hex_server["args"] == ["-c", 'exec "$HOME/.local/bin/mcp-hex" "$@"', "hex"]
wayland = settings["mcp_servers"]["wayland"]
assert wayland["default_tools_approval_mode"] == "prompt"
assert wayland["tool_timeout_sec"] > 150  # Allow the portal consent dialog to time out.
assert {"WAYLAND_DISPLAY", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS"} <= set(wayland["env_vars"])
servers = json.loads((tmp / "servers.json").read_text())
fixture_servers = json.loads((tmp / "fixture-servers.json").read_text())
home = tmp / "user home"
codex = home / ".codex/config.toml"
opencode = home / ".config/opencode/opencode.jsonc"
codex_source = "".join(
    f'[mcp_servers.{name}]\ncommand="/bin/sh"\nargs='
    + json.dumps(["-c", f'exec "$HOME/.local/bin/mcp-{name}"'])
    + "\n"
    for name in servers
)
codex_source += (
    '[mcp_servers.node_repl]\ncommand="/bin/sh"\nargs='
    + json.dumps(["-c", 'exec "$HOME/.local/bin/mcp-node-repl"'])
    + '\n[mcp_servers.custom]\ncommand="custom-server"\n'
)
for path, text in (
    (codex, codex_source),
    (
        opencode,
        json.dumps(
            {
                "update": "disable",
                "mcp": {
                    "servers": {
                        **{
                            name: {
                                "type": "local",
                                "command": ["{env:HOME}/.local/bin/mcp-" + name],
                            }
                            for name in servers
                        },
                        "custom": {"type": "remote", "url": "https://example.invalid"},
                    }
                },
            }
        ),
    ),
):
    path.parent.mkdir(parents=True, exist_ok=True)
    source = tmp / (path.parent.name + "-source" + path.suffix)
    source.write_text(text)
    path.symlink_to(source)
before = {
    p: (p.read_bytes(), p.resolve().stat().st_mtime_ns)
    for p in (codex, opencode)
}
capture = tmp / "capture.json"
env = dict(
    os.environ, HOME=str(home), CODEX_HOME=str(codex.parent), MCP_CAPTURE=str(capture)
)
for platform in ("linux", "macos"):
    subprocess.run(
        [wrappers / (platform + "-codex"), "mcp", "list"], env=env, check=True
    )
    result = json.loads(capture.read_text())
    assert result["args"][-2:] == ["mcp", "list"]
    assert result["path"].split(os.pathsep)[0] == str(home / ".local/bin")
    if platform == "macos":
        assert result["args"][:-2] == [
            "--config", "mcp_servers.node_repl.enabled=false",
            "--config", "mcp_servers.wayland.enabled=false",
        ]
    else:
        assert result["args"] == ["mcp", "list"]
    for name, server in fixture_servers[platform].items():
        subprocess.run(
            [wrappers / (platform + "-mcp-" + name), "extra argument"],
            env=env,
            check=True,
        )
        result = json.loads(capture.read_text())
        assert result["args"] == [*server.get("args", []), "extra argument"], (
            platform,
            name,
            result,
        )
    for value in (None, "", "_sysconfigdata_custom"):
        nixos_env = env.copy()
        if value is None:
            nixos_env.pop("_PYTHON_SYSCONFIGDATA_NAME", None)
        else:
            nixos_env["_PYTHON_SYSCONFIGDATA_NAME"] = value
        subprocess.run([wrappers / (platform + "-mcp-nixos")], env=nixos_env, check=True)
        assert json.loads(capture.read_text())["sysconfigdata"] == (value or None)


# Native JSON clients use portable shell launchers without PATH lookup.
bin_dir = home / ".local/bin"
bin_dir.mkdir(parents=True)
(bin_dir / "mcp-wayland").symlink_to(wrappers / "linux-mcp-wayland")
subprocess.run([wayland["command"], *wayland["args"], "doctor"], env=env, check=True)
assert json.loads(capture.read_text())["args"] == ["--portal", "doctor"]

# Exercise the exact apply wrappers without talking to a real Hex instance.
hex_dir = home / ".config/hex"
hex_dir.mkdir(parents=True)
vocabulary = hex_dir / "vocabulary.json"
vocabulary.symlink_to(root / "dotfiles/hex-3.5.2/.config/hex/vocabulary.json")
local = hex_dir / "hex-settings.local.json"
local.touch()
fake_hex = bin_dir / "hex"
fake_hex.write_text("""#!/bin/sh
printf '%s\\n' "$@" >> "$MCP_CAPTURE"
case "$1 $2" in
    'vocabulary list') exit "${HEX_LIST_STATUS:-0}" ;;
    'vocabulary add') exit "${HEX_ADD_STATUS:-0}" ;;
esac
""")
fake_hex.chmod(0o755)
settings_calls = ["settings", "apply", "./user home/.config/hex/hex-settings.json",
                  "settings", "apply", "./user home/.config/hex/hex-settings.local.json"]
probe = ["vocabulary", "list", "--json"]
additions = []
for entry in json.loads(vocabulary.read_text()):
    aliases = ",".join(entry.get("sounds_like", []))
    additions.extend(["vocabulary", "add", f"--sounds-like={aliases}", "--", entry["term"]])

for platform in ("linux", "macos"):
    apply = wrappers / (platform + "-hex-apply-settings")
    for args, variables, expected_calls in (
        ([], {}, settings_calls + probe + additions),
        (["--vocabulary-only"], {}, probe + additions),
        (["--install-model"], {"HEX_LIST_STATUS": "3"}, settings_calls + probe + ["model", "install"]),
    ):
        capture.write_text("")
        subprocess.run([apply, *args], env=env | variables, cwd=tmp, check=True)
        assert capture.read_text().splitlines() == expected_calls, platform

vocabulary.unlink()
vocabulary.write_text('[{"term":"--example name"}]')
capture.write_text("")
subprocess.run([apply, "--vocabulary-only"], env=env, cwd=tmp, check=True)
assert capture.read_text().splitlines() == probe + [
    "vocabulary", "add", "--sounds-like=", "--", "--example name"
]
for failure in ("HEX_LIST_STATUS", "HEX_ADD_STATUS"):
    result = subprocess.run([apply, "--vocabulary-only"], cwd=tmp, env=env | {failure: "1"}, capture_output=True)
    assert result.returncode != 0, failure
vocabulary.write_text('[{"term":"Valid"},{"term":"Bad","sounds_like":"not an array"}]')
capture.write_text("")
result = subprocess.run([apply, "--vocabulary-only"], cwd=tmp, env=env, capture_output=True)
assert result.returncode != 0 and capture.read_text().splitlines() == probe

commands = {name: "mcp-" + name for name in servers}
expected = dict.fromkeys(servers, [])
for name in commands.values():
    executable = bin_dir / name
    executable.write_text('#!/bin/sh\nfor arg do printf "%s\\n" "$arg"; done\n')
    executable.chmod(0o755)
for relative, key in (
    ("dotfiles/mcp/.config/mcp/mcp.json", "mcpServers"),
    ("dotfiles/vscode-1.106.2/.config/Code/User/mcp.json", "servers"),
):
    client = json.loads((root / relative).read_text())[key]
    assert client["codebase-memory"]["args"] == graph["args"]
    for name, server in client.items():
        if "command" not in server or not server.get("enabled", True):
            continue
        result = subprocess.check_output(
            [server["command"], *server.get("args", [])],
            env=dict(env, PATH="/nonexistent"),
            text=True,
        )
        assert result.splitlines() == expected[name], (relative, name, result)

# Check linked configuration through the real Codex parser without starting servers.
result = subprocess.run(
    [real_codex, "mcp", "list", "--json"],
    env=env,
    capture_output=True,
    text=True,
    check=True,
    timeout=30,
)
entries = {entry["name"]: entry for entry in json.loads(result.stdout)}
assert {*servers, "custom"} <= entries.keys()
assert entries["node_repl"]["transport"]["command"] == "/bin/sh"
portable = home / "portable"
portable.mkdir()
result = subprocess.check_output(
    [real_codex, "mcp", "get", "codebase-memory", "--json"],
    env=env | {"CODEX_HOME": str(portable)}, timeout=30,
)
assert json.loads(result)["transport"]["command"].endswith("/.local/bin/mcp-codebase-memory")

# Check linked configuration through the real OpenCode parser.
child_env = dict(
    env,
    XDG_CONFIG_HOME=str(home / ".config"),
    XDG_DATA_HOME=str(tmp / "data"),
    XDG_STATE_HOME=str(tmp / "state"),
    XDG_CACHE_HOME=str(tmp / "cache"),
    OPENCODE_CONFIG=str(opencode),
    OPENCODE_DISABLE_MODELS_FETCH="1",
)
for name in ("OPENCODE_CONFIG_CONTENT", "OPENCODE_CONFIG_DIR", "OPENCODE_DB"):
    child_env.pop(name, None)
subprocess.run(
    [real_opencode, "service", "set", "disabled", "true"],
    env=child_env,
    check=True,
    cwd=tmp,
    timeout=30,
)
result = subprocess.run(
    [real_opencode, "debug", "config"],
    env=child_env,
    capture_output=True,
    text=True,
    check=True,
    cwd=tmp,
    timeout=30,
)
config = next(
    entry["info"]
    for entry in json.loads(result.stdout)
    if entry.get("info", {}).get("mcp")
)
assert set(config["mcp"]["servers"]) == {*servers, "custom"}, config["mcp"]["servers"]
assert config["mcp"]["servers"]["dbhub"]["command"] == [
    str(home / ".local/bin/mcp-dbhub")
]
for path, original in before.items():
    assert path.is_symlink(), path
    assert (path.read_bytes(), path.resolve().stat().st_mtime_ns) == original, path
print("MCP launchers preserve linked configs and native client parsing.")
PYTHON
