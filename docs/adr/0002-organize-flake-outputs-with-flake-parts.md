# ADR 0002: Organize flake outputs with flake-parts

- Status: Accepted
- Date: 2026-07-10
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `fea561ef` moved host composition out of `flake.nix`. `209893da`
  later moved host composition to Den.

## Context

The flake entrypoint contained the composition of five NixOS systems. Changes to
one host required editing the shared entrypoint.

## Decision

Keep [flake.nix](../../flake.nix) as the input declaration and entrypoint. Use
flake-parts modules to organize outputs rather than defining each output inline.
Preserve the public configuration names and interfaces.

## Consequences

The original migration preserved the resulting system derivations. After
[ADR 0005: Use Den with dendritic feature ownership](0005-use-den-with-dendritic-feature-ownership.md),
flake-parts still organizes [outputs](../../nix/outputs.nix) such as packages,
images, development shells and checks. It no longer provides a parallel host
registry.
