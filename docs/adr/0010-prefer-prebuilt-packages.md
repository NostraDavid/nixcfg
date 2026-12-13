# ADR 0010: Prefer prebuilt packages

- Status: Accepted
- Date: 2026-12-13
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `093597f5` switched DBHub to prebuilt archives. `3d03567c` recorded
  this decision before the retrospective renumbering.

## Context

The DBHub updater used to build the application and its pnpm dependencies for
both Linux and macOS. A Linux host without an Apple Silicon builder could not
update either package. Upstream already publishes the built application and its
runtime dependencies.

## Decision

For local recipes in `pkgs/`, prefer an official upstream binary or prebuilt
distribution over compiling the application from source. This includes Python
wheels and ready-to-run JavaScript distributions. Installing dependencies,
patching library paths and wrapping a program for Nix are still appropriate.

Choose an artifact for the pinned version and target architecture. Check that it
preserves the required commands, features and local fixes. Pin each distinct
download by hash. Share a hash across platforms only when they use identical
bytes.

Build from source when no suitable release exists, a required patch needs
source, or the release cannot be verified or redistributed as needed. Record the
reason in the recipe so it can be revisited on a later update.

An updater may fetch hashes for other platforms without requiring their
builders. Test the packaged program on the selected platform before replacing
the pins. Evaluating a foreign derivation is not a runtime test.

## Consequences

Updates need fewer build tools and avoid unnecessary cross-platform builds. We
rely on upstream's build process. A pinned hash detects changed bytes, not how
they were produced. Keep functional checks when changing distributions.

For example, [DBHub](../../pkgs/dbhub/default.nix) uses the npm distribution for
the full CLI, web interface and demo, and the matching MCPB release for runtime
dependencies. The recipe compares the server entry points and tests SQL over
MCP. The MCPB bundle alone would drop the web interface and demo.
