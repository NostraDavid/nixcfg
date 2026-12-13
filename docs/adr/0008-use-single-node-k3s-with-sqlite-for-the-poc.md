# ADR 0008: Use single-node K3s with SQLite for the POC

- Status: Accepted
- Date: 2026-10-25
- Deciders: Repository owner
- Supersedes: None
- Superseded by: None
- History: The [POC decision](../k3s-poc.md) dates from 25 October. `771e929c`
  recorded the deployment on 26 October.

## Context

Direct NixOS services or containers would be simpler for a few fixed apps. The
experiment needed Kubernetes deployments, namespaces, network policy and health
checks. All candidate nodes would share one physical Proxmox host.

## Decision

Run [K3s](../../features/k3s/_nixos.nix) on one NixOS server VM and use SQLite
for the cluster datastore. This decision covers the proof of concept, not a
default deployment model for every service.

## Consequences

The POC can exercise routing, TLS, restarts and secret delivery without
operating a replicated datastore. It does not provide high availability. Adding
VMs on the same host would not protect against losing that host.
