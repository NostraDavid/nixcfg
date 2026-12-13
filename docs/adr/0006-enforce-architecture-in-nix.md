# ADR 0006: Enforce architecture in Nix

- Status: Accepted
- Date: 2026-10-20
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `209893da` introduced the policies with the Den migration.

## Context

Selecting a [Den feature](0005-use-den-with-dendritic-feature-ownership.md) does
not guarantee that the resulting system installs the intended program or
configures its launcher. Both composition and effective values matter.

## Decision

Check [aspect ownership and dependencies](../../policy/default.nix) and
[native configuration](../../policy/native.nix) in Nix. Use evaluation
assertions and fleet-wide checks, with negative fixtures for invalid cases.

OPA would add another policy language without a separate consumer. A proof over
an exported graph would still depend on the extractor faithfully representing
the evaluated configuration.

## Consequences

Invalid configurations can fail during evaluation.
`just architecture-structure-check` checks composition only. Use
`just architecture-check` for effective values and
[negative tests](../../checks/test-architecture.py) as well.
