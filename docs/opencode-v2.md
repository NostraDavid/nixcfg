# OpenCode v2

All configured machines install the pinned `opencode-v2` CLI package as
`opencode`. This replaces the v1 CLI entries in the workstation profiles. NixOS
hosts receive it as a system package; the portable Debian and macOS profiles
receive it through Home Manager.

## Desktop

Home Manager installs OpenCode Desktop on Wodan, Donar, Frigg, Bragi, Mimir2,
and Loki. It uses the official Linux AppImage on the first five and the official
Apple Silicon app on Loki. The CLI stays available; infrastructure VMs remain
CLI-only.

Open **OpenCode** from the application menu (on Loki, see **Home Manager Apps**
in `~/Applications`). The
[built-in browser](https://github.com/anomalyco/opencode/releases/tag/v2.4.0)
opens pages beside the conversation, and the agent can use those same tabs
without a browser MCP server. The managed profiles ask before agent calls to
this browser. Existing work or project rules may override this default. No
browser history, extensions, or credentials are imported by activation.
Playwright and Chrome DevTools MCP remain available for separate browser
sessions.

For native prompt queueing, choose **Settings → General → Follow-up behavior →
Queue**. Use **Steer** next to a queued prompt to send it into the current turn.

Use the Nix updater rather than accepting updates in the app. Linux disables
Desktop's updater; the signed macOS bundle retains its built-in update check.

## Packages and updates

The CLI pins a stable **2.x** release from the official platform-specific
`@opencode/cli-*` npm archives with fixed integrity hashes. Linux binaries are
patched for Nix's loader and libraries. The x86-64 builds use the baseline CPU
variant so they do not require AVX2.

CLI platforms are x86-64 Linux, ARM64 Linux, Apple Silicon macOS, and Intel
macOS.

The CLI wrapper disables automatic updates, and the workstation configuration
retains its disabled update setting. Update the managed packages together from
the Linux maintenance checkout:

```bash
just pkg-update opencode-v2
```

The updater checks the four platform-specific CLI npm integrity hashes and
prefetches both desktop assets from the same stable 2.x release. It builds both
Linux packages and restores both definitions on validation failure, including
existing local edits.

For a preview or a specific release, use:

```bash
./scripts/update-opencode-v2.sh --dry-run
./scripts/update-opencode-v2.sh 2.4.2
```

The preview performs discovery and prefetching into the Nix cache, but does not
edit the package definitions or build them. After updating, rebuild the target
host. Avoid using `opencode upgrade` to replace a Nix-managed installation.

## Configuration migration

The [upstream migration guide](https://opencode.ai/v2/docs/migrate-v1/) keeps
supported v1 configuration compatible. Our v2 configuration therefore retains
the existing agents, models, provider settings, MCP commands, and permissions.
The unsupported top-level `subagent_depth` setting moves under `experimental`.
The configuration uses native v2 `agents`, with `system` and ordered
`permissions` rules instead of the deprecated `agent`, `prompt`, and
`permission` fields. It also uses `update: "disable"`, `providers` with
`package` and `settings`, `snapshots`, provider-use `policies`, and
`mcp.servers` with `disabled` and separate timeout fields. Complete normalized
configuration snapshots were compared before and after conversion; the effective
settings are identical. The orchestrator prompt refers to the renamed `subagent`
tool.

The managed configuration is
`dotfiles/opencode-2.0.32/.config/opencode/opencode.jsonc`. The root model and
the default `master` agent both specify `openai/gpt-6.3-astra#xhigh`. The
`slave` subagent uses `openai/gpt-6.3-astra#medium`.

Provider policies allow Tensorx and OpenAI. Authentication remains local; no
credential is stored in the file. To connect OpenAI, use `/connect` in OpenCode
and choose OpenAI and the desired sign-in method. Alternatively, run
`opencode auth login openai` in a terminal. Without OpenAI credentials the
default model is unavailable; connect the provider or select another model with
`/models`.

The retired v1 and work-proxy configurations have been removed. The workstation
link selects the remaining personal configuration.

V2 does not provide v1's LSP diagnostics or a Core `doom_loop` permission
action. Its server API and plugin API have changed. Integrations outside this
repository that call v1 endpoints must be updated separately.

## MCP servers

The personal profile includes `agent-memory`, `chrome-devtools`,
`chromium-live`, `codebase-memory`, `dbhub`, `hex`, `nixos`,
`openaiDeveloperDocs` and `playwright`.

Both profiles use [automatic code graphs](loki-mcp.md#code-graphs) with one MCP
connection per directory. The launcher selects the current Git checkout.

DBHub uses the [local SQLite sandbox](dbhub-local.md).

Hex is available in all six managed interactive profiles. It reads only meetings
you copy into `hex-mcp/meetings` under your XDG data directory. The OpenCode
defaults ask before reading transcripts. Linux uses the pinned Hex flake; Loki
uses the pinned official Homebrew cask (Apple Silicon, macOS 15 or later). See
[the Hex setup](mcp-servers-wodan.md#hex-dicteren-en-vergadertranscripten).

### Using an existing Chromium tab on Linux

`playwright` and `chrome-devtools` run isolated browsers. For a tab already open
in the default Linux Chromium profile, use `chromium-live`. It attaches to
`~/.config/chromium`, not Google Chrome. The Codex-only browser skills need
Codex session metadata and are excluded in OpenCode. Codex is unchanged.

1. In **Chromium**, visit `chrome://inspect/#remote-debugging` and enable remote
   debugging for this task. No fixed debugging port or shell flags are needed.
2. Ask the primary agent to use the specific tab. Approve only the intended
   OpenCode tool calls and accept Chromium's connection prompt. The connection
   can see other tabs in the same profile. Use a separate session for unrelated
   sensitive work.
3. Confirm the agent can identify the intended tab. `opencode mcp list` only
   verifies the MCP process, not access to the browser. The agent disconnects
   after five idle minutes without closing Chromium. Disable remote debugging
   when finished.

The live connection uses the installed `chrome-devtools-mcp` binary directly. If
a new checkout lacks the executable, activate the workstation configuration
first. Use `/reload` if OpenCode missed an edit to the linked configuration.

## Prompt queue in the terminal

In the managed TUI, **Enter** queues ordinary prompts while the agent is
working. If the session is idle, it starts immediately. **Ctrl+X**, then
**Enter**, sends a draft as Steer or, with an empty input, steers the first
queued prompt. To steer a different prompt when the queue is visible, press
**Ctrl+X**, then **Q**, select the prompt, and press **Enter**.

This swaps two [terminal keybindings](https://opencode.ai/docs/cli/keybinds/),
not the Desktop setting. Use **Ctrl+X**, then **Enter**, for shell input and
local slash commands that cannot be queued.

## Activate and verify

Before first use, close v1 clients and back up your existing OpenCode config and
data directories. Nix activation does not migrate or delete session data; the
application controls any migrations when first started. The CLI preserves the
older nixpkgs `opencode-stable.db` choice when that file exists and the
canonical `opencode.db` does not. An explicit `OPENCODE_DB` override takes
precedence.

Activate the NixOS or Home Manager configuration on the target machine, then
check the selected executable:

```bash
command -v opencode
opencode --version
```

The version should report the pinned `opencode v2.x.y`. A prior curl/npm
installation earlier in `PATH` can still select another executable; remove that
installation or correct `PATH` if necessary.

V2 clients normally start or reuse a per-user background service. Use
`opencode service status` to inspect it and `opencode service restart` to load a
newly installed binary or changed configuration, including removed MCP servers.
Reopening the client alone can reuse the service's cached configuration. Run
`opencode debug config` after the restart to verify the loaded configuration.
`opencode --standalone` uses a private server instead. Terminal-client
preferences move from legacy `tui.json` files to `~/.config/opencode/cli.json`
on first startup. Home Manager links this writable file to
`dotfiles/opencode-2.0.32/.config/opencode/cli.json`, so changes made in the TUI
also update the checkout. The client uses this file for its terminal
preferences.

The managed personal `opencode.jsonc` contains the MCP configuration, including
Hex. Profiles without that file use a minimal `opencode.json` for code graphs,
Hex and the browser approval rule. This leaves a separately managed work
`opencode.jsonc` in place. If you already use the `opencode.json` filename on
such a profile, keep that source with a Home Manager override and add the Hex
entry and permissions there before switching.

V2 loads global and project `AGENTS.md` files, plus files listed in
`instructions`. Our global file links to the shared agent instructions. Code
navigation uses the shared CLI workflow.

Verify models and credentials, agent selection, MCP connectivity, permissions,
and a disposable session before relying on the migration for ongoing work. For
rollback, restore the earlier Nix generation and config/data backups; do not run
v1 against data or native v2-only configuration that v2 has migrated.

## Checks

```bash
bash checks/test-opencode-v2.sh
nix eval --impure --json --file checks/tooling.nix
```

The CLI test uses temporary XDG directories and private service instances. It
checks the personal configuration through real v2 normalization, provider
isolation for both agents, retained restrictions, database path selection, and a
running v2 API without model calls. The tooling check asserts installation on
every NixOS host, Debian and macOS, and rejects remaining v1 entries in the
managed workstation profiles. macOS/ARM execution and live provider credentials
require validation on those machines.
