# ADR 0004: Generate the module map from evaluation

- Status: Accepted
- Date: 2026-10-20
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `40655c11` introduced the evaluated map. `55407164` added Den
  features, profiles and policy results.

## Context

A handwritten list of which machines use each module can drift from the actual
configuration. Reading import statements alone also misses how the evaluated
graph varies by machine.

## Decision

Generate the [module map](../module-map.md) and its reviewable snapshot from
[evaluated configuration graphs](../../scripts/module-graph.nix). Show Den
membership separately from native imports. Never replace the snapshot with a
partial evaluation.

## Consequences

Run `just module-map` after structural changes and `just module-map-check` to
detect drift. An import does not prove that a capability is enabled. Use the
[effective configuration checks](0006-enforce-architecture-in-nix.md) for that.
