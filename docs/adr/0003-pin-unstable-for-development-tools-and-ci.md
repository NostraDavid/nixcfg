# ADR 0003: Pin unstable for development tools and CI

- Status: Accepted
- Date: 2026-10-19
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `d3cce6c6` aligned development tools and CI. `209893da` preserved the
  package source split during the Den migration.

## Context

Standalone tools can move faster than the operating system. Different versions
of a formatter or linter on a workstation and in CI can give different results
for the same checkout.

## Decision

Use the same pinned `nixpkgs-unstable` input for standalone development tools
and their CI counterparts. Keep system components, compiler/runtime pairs and
explicit major versions on their established sources. Keep local release pins
explicit rather than switching everything to unstable.

## Consequences

Tool updates are reviewable independently of system upgrades. The
[package sets](../../nix/packages.nix) and
[tooling checks](../../checks/tooling.nix) must distinguish the two policies.
Choosing a source for a local recipe is covered by
[ADR 0010: Prefer prebuilt packages](0010-prefer-prebuilt-packages.md).
