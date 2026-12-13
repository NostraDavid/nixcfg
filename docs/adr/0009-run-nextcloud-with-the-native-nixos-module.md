# ADR 0009: Run Nextcloud with the native NixOS module

- Status: Accepted
- Date: 2026-11-16
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: `759c5c28` recorded the design and the deployment checks performed on
  15 November.

## Context

The Nextcloud VM already uses NixOS to manage PHP, PostgreSQL, Redis and the
system image. The official container would introduce separate image pins,
container permissions and mutable application code.

## Decision

Run Nextcloud through the
[native NixOS module](../../features/nextcloud/_nixos.nix) on its own VM. Manage
the application and its supporting services together rather than introducing a
separate container lifecycle.

## Consequences

Upgrades must account for the application, database and persistent data
together. The [deployment guide](../nextcloud.md) describes the checks for LDAP
access, WebDAV, restarts and credential rotation.
