#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
package=$(nix build "path:$root#opencode-v2" --no-link --print-out-paths)
opencode="$package/bin/opencode"

export XDG_CONFIG_HOME="$tmp/config"
export XDG_DATA_HOME="$tmp/data"
export XDG_STATE_HOME="$tmp/state"
export XDG_CACHE_HOME="$tmp/cache"
export OPENCODE_DISABLE_MODELS_FETCH=1
unset OPENCODE_DB OPENCODE_CONFIG OPENCODE_CONFIG_DIR OPENCODE_CONFIG_CONTENT NIXPKGS_OPENCODE_DISABLE_LEGACY_DB_WORKAROUND
mkdir -p "$XDG_CONFIG_HOME/opencode" "$XDG_DATA_HOME/opencode"
cd "$tmp"
"$opencode" --version
# Keep every probe private rather than registering a background service.
"$opencode" service set disabled true
ln -s "$root/dotfiles/opencode-2.0.32/.config/opencode/opencode.jsonc" "$XDG_CONFIG_HOME/opencode/opencode.jsonc"
ln -s "$root/dotfiles/opencode-2.0.32/.config/opencode/cli.json" "$XDG_CONFIG_HOME/opencode/cli.json"
"$opencode" debug config >"$tmp/personal.json"
node --input-type=module - "$tmp/personal.json" <<'JS'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const config = JSON.parse(readFileSync(process.argv[2], "utf8"))[0].info;
const cli = JSON.parse(readFileSync(`${process.env.XDG_CONFIG_HOME}/opencode/cli.json`, "utf8"));
assert.equal(cli.session.permissions, "prompt");
const source = JSON.parse(readFileSync(`${process.env.XDG_CONFIG_HOME}/opencode/opencode.jsonc`, "utf8"));
for (const key of ["agent", "autoupdate", "permission", "provider", "snapshot", "enabled_providers", "disabled_providers", "plugin"]) {
    assert.ok(!(key in source), `Deprecated v1 configuration key: ${key}`);
}
assert.ok(source.mcp.servers, "Use native v2 mcp.servers");
for (const server of Object.values(source.mcp.servers)) {
    assert.ok(!("enabled" in server), "Use native v2 MCP disabled");
    assert.notEqual(typeof server.timeout, "number", "Use native v2 MCP timeout fields");
}
for (const agent of Object.values(source.agents)) {
    assert.ok(!("prompt" in agent) && !("permission" in agent), "Use native v2 agent fields");
}
assert.equal(config.update, "disable");
assert.equal(config.default_agent, "master");
assert.deepEqual(Object.keys(config.agents).sort(), ["master", "slave"]);
assert.equal(config.agents.master.mode, "primary");
assert.equal(config.agents.slave.mode, "subagent");
assert.equal(config.experimental.subagent_depth, 1);
assert.deepEqual(config.plugins ?? [], []);
assert.deepEqual(config.skills, ["~/.codex/skills", "~/.codex/skills/.system", "~/.codex/plugins/cache"]);
for (const [action, resource, effect] of [
    ["browser", "*", "ask"],
    ["chromium-live_*", "*", "ask"],
    ["skill", "control-chrome", "deny"],
    ["skill", "control-in-app-browser", "deny"],
    ["*", "*", "ask"],
    ["edit", "*", "allow"],
    ["edit", "dotfiles/codex-*/.codex/*", "ask"],
    ["edit", "dotfiles/opencode-*/.config/opencode/*", "ask"],
    ["edit", "dotfiles/git-*/.config/git/hooks/*", "ask"],
    ["shell", "*", "ask"],
    ["shell", "git status *", "allow"],
    ["shell", "git diff", "allow"],
    ["shell", "git push *", "ask"],
    ["shell", "git reset --hard *", "ask"],
    ["shell", "git commit *", "ask"],
    ["shell", "rm -rf *", "deny"],
    ["external_directory", "*", "ask"],
    ["hex_*", "*", "ask"],
    ["opencode_list_mcp_resources", "hex", "ask"],
    ["opencode_read_mcp_resource", "hex:*", "ask"],
]) {
    const rule = config.permissions.findLast(rule =>
        (rule.action === "*" || rule.action === action) &&
        (rule.resource === "*" || rule.resource === resource)
    );
    assert.equal(rule?.effect, effect, `${action} ${resource}`);
}
for (const rule of config.permissions.filter(rule => rule.effect === "allow")) {
    assert.notEqual(rule.action, "*");
    if (rule.action === "shell") {
        assert.ok(!["*", "git *", "git push *", "just *", "sed *", "fd *", "rg *"].includes(rule.resource));
    }
}
assert.deepEqual(config.agents.master.permissions, [
    { action: "subagent", resource: "*", effect: "deny" },
    { action: "subagent", resource: "slave", effect: "allow" },
]);
assert.deepEqual(config.agents.slave.permissions, [
    { action: "subagent", resource: "*", effect: "deny" },
    { action: "chromium-live_*", resource: "*", effect: "deny" },
]);
const servers = config.mcp.servers;
assert.deepEqual(servers["chromium-live"].command, [
    `${process.env.HOME}/.local/bin/chrome-devtools-mcp`,
    "--autoConnect",
    `--userDataDir=${process.env.HOME}/.config/chromium`,
    "--idleTimeout=5m",
    "--no-usage-statistics",
    "--no-performance-crux",
]);
for (const name of ["chrome-devtools", "playwright"]) {
    assert.deepEqual(servers[name].command, [`${process.env.HOME}/.local/bin/mcp-${name}`]);
}
const provider = "tensorx";
assert.deepEqual(Object.keys(config.providers).sort(), ["openai", provider]);
for (const model of ["gpt-6.2-astra", "gpt-6.2-sol"]) {
    assert.deepEqual(config.providers.openai.models[model].limit, { context: 1000000, input: 872000, output: 128000 });
}
assert.equal(source.model, "openai/gpt-6.3-astra#xhigh");
assert.deepEqual(config.model, config.agents.master.model);
assert.deepEqual(config.agents.master.model, {
    providerID: "openai",
    model: "gpt-6.3-astra",
    variant: "xhigh",
});
assert.deepEqual(config.agents.slave.model, {
    providerID: "openai",
    model: "gpt-6.3-astra",
    variant: "medium",
});
assert.deepEqual(config.policies.filter(rule => rule.action === "provider.use"), [
    { action: "provider.use", resource: "*", effect: "deny" },
    { action: "provider.use", resource: provider, effect: "allow" },
    { action: "provider.use", resource: "openai", effect: "allow" },
]);
assert.equal(config.providers.tensorx.package, "aisdk:@ai-sdk/openai-compatible");
assert.deepEqual(Object.keys(config.providers.tensorx.models).sort(), [
    "deepseek/deepseek-v4.1-flash-1017", "qwen/qwen3.8-flash-next", "z-ai/glm-5.3-flash",
]);
assert.equal(config.providers.tensorx.settings.baseURL, "https://api.tensorx.ai/v1");
const expectedServers = ["agent-memory", "chrome-devtools", "chromium-live", "dbhub", "hex", "nixos", "openaiDeveloperDocs", "playwright"];
assert.deepEqual(Object.keys(config.mcp.servers).sort(), expectedServers);
for (const server of Object.values(config.mcp.servers)) assert.equal(server.disabled, false);
assert.deepEqual(config.mcp.servers.hex.command, [`${process.env.HOME}/.local/bin/mcp-hex`]);
assert.equal(config.mcp.servers.hex.protocol, "legacy");
assert.equal(config.mcp.servers.openaiDeveloperDocs.url, "https://developers.openai.com/mcp");
assert.ok(!("node_repl" in config.mcp.servers));
assert.deepEqual(config.mcp.servers.dbhub.command, [`${process.env.HOME}/.local/bin/mcp-dbhub`]);
JS

# Profiles without the personal provider config get Hex and the browser rule.
rm "$XDG_CONFIG_HOME/opencode/opencode.jsonc"
ln -s "$root/dotfiles/opencode-2.0.32/hex-only/.config/opencode/opencode.json" \
    "$XDG_CONFIG_HOME/opencode/opencode.json"
"$opencode" debug config >"$tmp/minimal.json"
node --input-type=module - "$tmp/minimal.json" "$tmp/personal.json" <<'JS'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sources = JSON.parse(readFileSync(process.argv[2], "utf8"));
const minimal = sources.find(source => source.info?.mcp?.servers?.hex).info;
const full = JSON.parse(readFileSync(process.argv[3], "utf8"))[0].info;
assert.deepEqual(minimal.mcp.servers, { hex: full.mcp.servers.hex });
assert.deepEqual(minimal.permissions, full.permissions.filter(rule => rule.action === "browser" || rule.action === "hex_*" || rule.resource === "hex" || rule.resource === "hex:*"));
assert.equal(minimal.permissions.length, 4);
assert.deepEqual(minimal.providers ?? {}, {});
JS
rm "$XDG_CONFIG_HOME/opencode/opencode.json"

# Path inspection must preserve the old nixpkgs database selection without opening it.
rm -f "$XDG_DATA_HOME/opencode/"*.db*
touch "$XDG_DATA_HOME/opencode/opencode-stable.db"
test "$("$opencode" debug paths db)" = "$XDG_DATA_HOME/opencode/opencode-stable.db"
touch "$XDG_DATA_HOME/opencode/opencode.db"
test "$("$opencode" debug paths db)" = "$XDG_DATA_HOME/opencode/opencode.db"
test "$(OPENCODE_DB=custom.db "$opencode" debug paths db)" = "$XDG_DATA_HOME/opencode/custom.db"
test ! -s "$XDG_DATA_HOME/opencode/opencode-stable.db"
rm "$XDG_DATA_HOME/opencode/"*.db

# Exercise the actual v2 service without credentials, model calls or MCP processes.
printf '{"update":"disable"}\n' >"$XDG_CONFIG_HOME/opencode/opencode.jsonc"
timeout 30 "$opencode" api --standalone server.info >"$tmp/server.json"
node --input-type=module - "$tmp/server.json" <<'JS'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
assert.match(JSON.parse(readFileSync(process.argv[2], "utf8")).version, /^2\./);
JS
echo 'OpenCode v2 config, database paths and private API checks passed.'
