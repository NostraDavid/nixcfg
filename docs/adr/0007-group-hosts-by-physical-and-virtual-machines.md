# ADR 0007: Group hosts by physical and virtual machines

- Status: Accepted
- Date: 2026-10-20
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `c02e1fd9` consolidated the definitions and assets of eleven
  configurations after the Den migration.

## Context

Host definitions, hardware configuration, certificates and helpers lived in
separate trees. Changing one machine required finding its files in several
places.

## Decision

Give each machine a directory under `hosts/physical/` or `hosts/virtual/`.
Register its `default.nix` in [hosts/default.nix](../../hosts/default.nix). Keep
identity, hardware, state versions and machine-specific assets there. Use the
same layout for standalone Home Manager machines.

## Consequences

The path describes where a machine runs, not whether it is a server, a
workstation or a work device. Reusable behavior stays in
[features and profiles](0005-use-den-with-dendritic-feature-ownership.md).
