# ADR 0005: Use Den with dendritic feature ownership

- Status: Accepted
- Date: 2026-10-20
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `369c503b` and `3947e502` introduced vertical features in July.
  `209893da` migrated composition to Den.

## Context

Host, role and Home Manager trees split the implementation of a single feature
across several places. The migration also had to preserve public modules and the
factories used by external work configurations.

## Decision

Use Den's entity and context model for hosts, users, homes and aspects. Adopt
the **feature ownership** principle of the dendritic pattern, not strict
conformance to that pattern. Keep a feature's native modules and private helpers
together in `features/`. Profiles compose features; hosts select profiles and
supply machine-specific values.

Replace the old registry rather than wrapping it in Den. A wrapper would leave
two ways to compose the same system. Keep thin adapters at public boundaries.

## Consequences

Use named Den `includes` to select other features instead of importing their
private modules. [Flake-parts](0002-organize-flake-outputs-with-flake-parts.md)
retains its role for outputs. The [architecture guide](../architecture.md)
defines the boundaries; the [migration comparison](../architecture-migration.md)
records what was preserved and what was not tested.
