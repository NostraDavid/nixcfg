# ADR 0001: Link dotfiles to the live checkout

- Status: Accepted
- Date: 2025-10-16
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `8f9e7c87` changed the link targets. `ba762559` made the rule
  explicit.

## Context

Linking an application's configuration to a Nix store snapshot left it reading
an older version after an edit in the checkout. Applying a local change then
required another activation.

## Decision

Every deployed file from `dotfiles/` must be a direct symlink to the live
checkout. Keep application settings in their native format. Use
[Home Manager integration](../../features/dotfiles/default.nix) to install links
and put machine-specific paths in wrappers or the environment.

## Consequences

Edits take effect without `just switch`. Moving or deleting the checkout can
break the links. Rolling back a system generation does not roll back the file
contents; use Git for that.
