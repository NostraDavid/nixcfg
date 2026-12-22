---
changelog:
  2025-06-27: "initial file"
  2025-07-23: "stabilized on nix flakes"
  2026-03-08: "add repo direnv basics"
  2026-07-10: "move host composition to flake-parts modules"
  2026-11-01: "remove Herdr GPUI integration and configuration; retain the official app and core"
---

# NostraDavid's nixconfig & dotfiles

Den composes NixOS, Debian Home Manager, and nix-darwin configurations from
feature-owned aspects. Hosts and users live in `hosts/physical/`; profiles
select features. Proxmox guests, provisioning, deployment recipes and service
documentation moved to `Thaumatorium/proxmox-infra` on Forgejo. Run guest
commands there. Never run OpenTofu against leftover local state here.
[Configuration architecture](docs/architecture.md) defines the axes, dependency
rules, public interfaces, and enforced policies.

[The generated module map](docs/module-map.md) shows imports per machine,
optional workstation profiles, unobserved files, and possible absorption
candidates. Run `just module-map` to create the offline interactive diagrams at
`reports/module-map/index.html`. Run `just module-map-check` after module
changes; CI checks the snapshot and uploads the HTML as the `module-map`
artifact.

Run `just architecture-check` to check dependency boundaries and effective host
capabilities. These policies also run during configuration evaluation and CI.
They use evaluated configuration, not only directory names. For fast feedback on
Den composition alone, run `just architecture-structure-check`.

## Optional private workstation profile

Use `just test`, `just boot` or `just switch` from this checkout for a personal
NixOS deployment. The recipes resolve the private checkout at
`~/dev/Thaumatorium/proxmox-infra/trunk` before sudo. When present, only
`infra/workstations/site` and `certs` are passed as local data inputs. An
incomplete checkout stops deployment. These paths must contain no secrets. The
public lock file stays portable. Plain `nix build` and direct
`nixos-rebuild --flake .` use the public defaults.

For a local evaluation without activation, run in Bash from the repository root.

```bash
source scripts/workstation-options.sh
nix eval "${opts[@]}" --raw .#nixosConfigurations.wodan.config.system.build.toplevel.drvPath
```

OpenSSH reads machine-specific Forgejo rules directly from the private checkout.
The Git hook and repository tools read the same host as the Forgejo CLI. Keep
the two checkouts separate and never apply the old migration patch.

## Usage

For Forgejo issues, see the [Dutch ticket guide](.forgejo/README.md) for
templates, worked examples and the definitions of ready and done.

```bash
# apply the wodan configuration
just switch wodan
```

The standard Just deployment recipes use the Git-backed flake. To include a new
source file before committing it, run `git add -N -- <file>` for that file. Do
not add local secrets, generated files, or deployment state. See
[workstation secrets](docs/workstation-secrets.md) for the Wodan pilot, recovery
and the authentication boundaries of the update recipes.

### Agent permissions

Codex defaults to `workspace-write` with `on-request` approvals. Network access
stays enabled so commands can reach the Nix daemon on Linux. This also permits
outbound connections. Treat the live dotfiles in this checkout as writable,
including the agent configuration and Git hooks.

If Nix reports a read-only SQLite cache in the sandbox, give the command a
temporary cache. A fresh cache can require downloading flake inputs again.

```bash
(
  cache=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$cache"' EXIT
  XDG_CACHE_HOME="$cache" nix eval --raw .#nixosConfigurations.wodan.config.networking.hostName
)
```

The personal OpenCode profile allows shell commands by default. The terminal UI
automatically accepts permission requests, including those for commits and
access outside the project. Explicit `deny` rules still apply. Shell commands
run with your user's permissions.

### Upgrade and review the output

Run `just upgrade` to update the flake and packages, activate the host, push to
Cachix, and run `just gc-old`. It stops at the first failed stage and prints the
log directory. The checkout keeps the console output and individual package logs
for its most recent upgrade. The next upgrade replaces those logs.

Bulk Cachix pushes skip ACLI, Supergif and the upstream builds of uv and
mdschema. Supergif has no published code license or tagged releases. Its source
revision stays pinned during `just pkgs`. On Wodan, `just pkgs` and
`just cachix-push-all` also apply the host's package filter. Use
`just pkg-update <package>` or `just cachix-push <package>` to request a package
explicitly.

`just pkg-update dbhub` uses the prebuilt npm distribution (including the web
workbench and demo) and the bundled dependencies from the matching GitHub MCPB
release. Linux and macOS share both archive hashes. The updater verifies the
package and MCP SQL check on the current system before replacing the pins.

Run `just fix` after a failed upgrade or to check a successful one for warnings.
It uses the default model and provider from your global OpenCode configuration,
and reuses the configured API key or active OpenAI sign-in. No separate review
endpoint, model, or API key is required. Run it only if that provider may
receive repository content and filtered upgrade logs. For ChatGPT sign-in, the
reviewer borrows the current access token without copying or rotating its
refresh token. Reconnect in OpenCode if the sign-in has expired.

A verified fix appears as unstaged changes in your checkout. Inspect the diff
and run `just upgrade` again when you want to use it. An unresolved issue,
conflict, or review failure gives `just fix` a nonzero exit status.

Set `NIXCFG_OPENCODE_REVIEW=1` to also start reviews after standalone
`just update` and `just pkgs` runs. Add `--follow` to see review progress. Both
commands return the updater's exit status.

The reviewer requires Linux and Nix-installed `opencode` and `bwrap` on `PATH`.
It starts a private OpenCode session in a temporary checkout without the normal
profile's agents, plugins, and MCP servers. Review shell commands cannot access
the network or provider credentials. Without the host Nix daemon, a repair that
needs a build the reviewer cannot run remains unresolved. Review logs and any
proposed `fix.patch` are in the private directory printed by the command.
Filtering removes common credentials and private keys. Automatic edits are
limited to the flake, local packages, updater scripts and package recipes.
Changes outside that scope, or fixes that conflict with edits since the run, are
kept as a patch for manual review. A live review stops after ten minutes without
output. Set `NIXCFG_REVIEW_WAIT_SECONDS` to change that limit.

### Debian and macOS workstations

This flake defines `mimir2` and `loki`. The work repository extends them with
`lib.mkMimir2` and `lib.mkLoki`. See
[Connect a work configuration to nixcfg](docs/work-repo-integration.md) for the
flake input, module hooks, work files, and switch commands.

To install multi-user Nix on macOS before applying nix-darwin, run:

```bash
./scripts/bootstrap-macos.sh
# Or, when `just` is already available:
just bootstrap-macos
```

The installer uses build-user IDs starting at 600 and build-group ID 600. It
prompts for administrator access and skips installation when Nix is present.
Open a new terminal afterward and follow the nix-darwin instructions linked
above.

### Bootstrap a new machine

From a checkout on a standard NixOS installation, add the current machine with:

```bash
./scripts/bootstrap-host.sh donar
```

The script generates the hardware configuration, registers the host, detects a
laptop from its battery, and evaluates the resulting flake. Existing hosts are
never overwritten. The machine type can also be selected explicitly:

```bash
./scripts/bootstrap-host.sh donar laptop
# Or, when `just` is already available:
just bootstrap-host donar laptop
```

### direnv

```bash
direnv allow
```

The default flake dev shell provides Git, Git LFS, and Just to bootstrap a clean
NixOS install. Home Manager installs day-to-day tools; CI obtains its validation
tools separately. Optional local environment variables can live in
`.envrc.local`.

Standalone development tools, formatters, linters, language servers,
vulnerability scanners, and modern CLI utilities follow the pinned unstable
package set. CI uses the same packages through
`legacyPackages.x86_64-linux.unstable`. System components, compiler/runtime
compatibility pairs, and explicit major versions such as Node 24, JDK 17,
PostgreSQL 17, and Helm 3 retain their existing package sources. Local release
packages retain their explicit pins.

VS Code uses Ruff from the environment rather than its bundled binary. The
repository's `ruff.toml` shares lint rules with the CLI, selects all stable
rules, and documents exceptions for this script repository. Import sorting,
correctness, and security checks remain enabled. Type annotations are required;
docstrings are optional for now, and assertions are allowed in tests. New stable
rules become active when Ruff is updated. Fixes are opt-in, and unsafe fixes are
disabled unless explicitly requested on the CLI.

After changing package sources, activate the relevant NixOS or Home Manager
configuration and restart the editor's language servers.

## Notes

- [OpenCode v2](docs/opencode-v2.md) covers the pinned CLI on all machines,
  configuration compatibility, and migration checks.
- [Loki keyboard and terminal shortcuts](docs/loki-windows-shortcuts.md) covers
  the removal of Karabiner and the VS Code terminal bindings.
- `docs/` contains script files with nifty commands.
- [Wodan security reports and advisory VEX](docs/security-vex.md) explains the
  raw scan gates and configuration-aware comparison reports.
- `hosts/physical/<name>/` declares Den hosts and homes, select profiles, and
  own identity, hardware, state versions, machine overrides, and supporting
  files. Each host has a `default.nix` entrypoint.
- `profiles/` composes features into reusable workstation profiles.
- `features/` owns each capability's NixOS, Darwin, and Home Manager
  implementations together with its private scripts and helpers.
- `nix/` contains package sets, Den evaluation, construction adapters, public
  exports and flake-parts integration.
- `policy/` enforces aspect dependencies, native module provenance, and
  effective capabilities such as Pinta and stable MCP launchers.
- `dotfiles/` contains dotfiles for various applications; the Home Manager
  mappings live in `features/dotfiles/` and `features/terminal-core/`.
- The NixOS construction adapter derives the editable checkout from `repoSubdir`
  (default: `~/dev/NostraDavid/nixcfg/trunk`) and passes it to Home Manager as
  `repoRoot`; a host composition can override `repoSubdir` when its checkout
  lives elsewhere.
- `flake.nix` is the thin entry point for the whole configuration.
