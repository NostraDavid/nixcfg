# Stable MCP commands on all machines

The `mcp` Den aspect in `features/mcp/default.nix` configures these servers for
Codex and OpenCode on Wodan, Donar, Frigg, Bragi, Mimir2 and Loki:

- Agent-memory, using Engrim
- Codebase Memory for local code graphs
- DBHub
- Chrome DevTools
- Playwright
- NixOS

The shared server definitions include Exa and OpenAI Developer Docs. VS Code and
the shared MCP JSON use the same local launchers.

## Code graphs

The `mcp` aspect installs the pinned unstable `codebase-memory-mcp`. Codex, both
OpenCode profiles, Oh My Pi and VS Code use `~/.local/bin/mcp-codebase-memory`.
The Codex launcher supplies the server when the user's own config lacks the
entry. T3 Code registers the same launcher for its agents. Avoid setting a fixed
working directory or pooling a single connection across different checkouts.

Home Manager enables automatic indexing and watching, disables the web UI and
limits each index worker to 1024 MiB. The launcher restores these settings after
a cache reset. On the first MCP connection it selects the Git root, including
for a session in a subdirectory. Outside Git it starts in inspection mode. Each
checkout gets its own local database. The default automatic index limit is
50,000 files. An active connection watches for changes, including uncommitted
edits. The last disconnect releases the watch. When a checkout changes commits
between sessions, the launcher refreshes its previous graph before reconnecting.
Do not start a permanent daemon to index all repositories.

Use `list_projects` to match the absolute checkout path and `index_status` to
check readiness and watch state. A new or reopened index can lag behind the
working tree. Verify results against source, especially for dynamic Nix imports.
Keep using the [evaluated module map](module-map.md) for composition. CTX
provides session history and Engrim stores durable decisions.

On the first connection each day, the launcher checks linked worktrees it has
seen. It removes at most four indexes per connection and resumes a backlog on
the next connection. After seven days without a connection, a missing checkout
is eligible for cleanup only if Git also removed its worktree registration and
the common repository is still available. Cleanup skips graphs with an ADR
sidecar. It never removes source files or runs Git maintenance.

## Dependencies

Nix installs the server packages. The NixOS MCP server uses stable nixpkgs
because unstable's FastMCP dependency is incompatible with MCP SDK 2.x.

Home Manager installs local MCP commands under `~/.local/bin/mcp-*`. Native
client dotfiles refer to those commands with supported environment expansion or
a `/bin/sh` launcher. Platform-specific arguments belong to the command
wrappers. Package updates change the executables without changing the client
files.

Node REPL is excluded from the OpenCode dotfiles on every host. On Loki, the
Codex command wrapper disables Node REPL, and Home Manager omits its runtime.

On Linux, Nix supplies the Codex Node REPL runtime and a stable Chromium link.
The `codex-browser` aspect in `features/codex-browser/default.nix` retains the
native Codex Node REPL, browser plugins and CUA launcher on Wodan, Frigg and
Bragi. CUA remains disabled in the client configuration, matching its previous
setting.

On Loki, the browser servers require an installed Google Chrome. Both start
headless, isolated browser sessions. Chrome DevTools usage statistics and CrUX
requests are disabled.

DBHub uses `~/.config/dbhub/local.toml` and a separate SQLite sandbox at
`~/.local/share/dbhub/local.sqlite`. It does not connect to Wodan's database or
other databases. The sandbox directory has mode 700.

## Wayland desktop access in Codex

On Linux, Home Manager installs `wayland-mcp` and the `mcp-wayland` launcher.
The launcher passes `--portal`. The Codex CLI wrapper disables this server on
macOS. After activation, restart Codex from the Wayland session and check the
configuration and available capabilities without capturing the screen.

```bash
codex mcp get wayland
~/.local/bin/mcp-wayland doctor
```

Codex asks for approval for each tool call. On KDE, the first capture or input
request also opens a desktop portal dialog. Share only the intended screen or
window. Screenshots sent to Codex can contain private information.

For GUI tests, ask Codex to start a private desktop with `sandbox_start`, select
the returned target with `target_select`, and launch the test app there. The
package supplies headless Sway. This separates desktop input and display.
Applications still have access to your files and network. Use `sandbox_stop`
when done.

## Activation

Apply each machine's existing NixOS, Home Manager or nix-darwin configuration.
The shared `mkLoki` constructor includes this setup, including when the work
repository supplies a different username or home directory.

The client configurations remain directly linked to their live dotfiles.
Activation never replaces these links with generated copies. Edit the native
client file to select servers; source edits need no Nix switch. A work module
that selects its own configuration must include the wanted MCP entries there.
The existing `opencode-mcp-*` browser names remain aliases for work
repositories.

Engram and Engrim remain memory backends behind the `agent-memory` command.
Their databases are retained.

Restart Codex, and run `opencode service restart` before checking:

```bash
codex mcp list
opencode mcp list
```

## Checks

```bash
bash checks/test-loki-mcp.sh
nix eval --impure --json --file checks/tooling.nix
```

The tests evaluate all six machine homes and a custom work username. They check
stable paths for local servers, retain the special Codex launchers on Wodan,
Frigg and Bragi, and exercise configuration preservation and malformed input.
Static client launchers also run with a home directory containing spaces and no
usable PATH. The tests also verify removal of existing Node REPL registrations
on Loki. Real macOS server connections still need a check on Loki after
activation.
