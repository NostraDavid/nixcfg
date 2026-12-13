# Repository instructions

## Architecture decisions

Before editing, follow the [architecture decisions](docs/adr/README.md) that
apply to the change.

### Configuration and checks

- **Flake outputs:** Keep `flake.nix` thin. Organize outputs with flake-parts
  and preserve public interfaces
  ([ADR 0002](docs/adr/0002-organize-flake-outputs-with-flake-parts.md)).
- **Features and profiles:** Use Den for composition. Keep native modules and
  private helpers together in `features/`. Profiles select features through
  named `includes`; hosts select profiles. This adopts dendritic feature
  ownership, not the strict pattern
  ([ADR 0005](docs/adr/0005-use-den-with-dendritic-feature-ownership.md)).
- **Hosts:** Keep each machine's identity, hardware and assets together under
  `hosts/physical/` or `hosts/virtual/`. Register its entrypoint in
  `hosts/default.nix`
  ([ADR 0007](docs/adr/0007-group-hosts-by-physical-and-virtual-machines.md)).
- **Architecture rules:** Enforce composition and effective configuration in
  Nix. Run `just architecture-check` for both;
  `just architecture-structure-check` checks composition only
  ([ADR 0006](docs/adr/0006-enforce-architecture-in-nix.md)).
- **Module map:** After structural changes, regenerate the map with
  `just module-map` and verify it with `just module-map-check` instead of
  editing the snapshots by hand
  ([ADR 0004](docs/adr/0004-generate-the-module-map-from-evaluation.md)).

### Packages and tooling

- **Development tools and CI:** Use the same pinned `nixpkgs-unstable` input.
  Preserve established sources for system components, runtime pairs and explicit
  major versions
  ([ADR 0003](docs/adr/0003-pin-unstable-for-development-tools-and-ci.md)).
- **Local recipes and updaters:** Prefer official prebuilt releases. Pin each
  distinct download by hash, explain source builds in the recipe and test on the
  selected platform before replacing pins
  ([ADR 0010](docs/adr/0010-prefer-prebuilt-packages.md)).

### Service deployment

- **K3s proof of concept:** Use one server VM with SQLite. This is not the
  default for other services
  ([ADR 0008](docs/adr/0008-use-single-node-k3s-with-sqlite-for-the-poc.md)).
- **Nextcloud:** Manage the application and its supporting services together
  through the native NixOS module on its own VM
  ([ADR 0009](docs/adr/0009-run-nextcloud-with-the-native-nixos-module.md)).

## Dotfiles

For application settings and Home Manager links, follow
[ADR 0001](docs/adr/0001-link-dotfiles-to-the-live-checkout.md).

Every deployed file from `dotfiles/` MUST remain directly symlinked to the live
checkout. NO EXCEPTIONS. Do not copy, render, template, or regenerate these
files. Keep machine-specific paths in executable wrappers or the process
environment. Edits to dotfiles must take effect without `just switch`.
