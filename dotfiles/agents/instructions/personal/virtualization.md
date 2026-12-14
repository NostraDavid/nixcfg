# Virtualization and placement

## Current

The production Proxmox node hosts standalone guests and a single K3s server VM
using SQLite. Multiple guests on one machine share a failure domain. The
`forgejo-lab` guest belongs to Wodan's disposable nested lab. Check
`docs/proxmox-app-vms.md` or `docs/proxmox-lab.md` before choosing a target.
OpenTofu covers only part of the estate; a missing resource declaration is not
proof that a VM is absent.

## Target

Prefer OCI containers on K3s for our own apps after rollout and recovery checks
pass. Use standalone VMs for isolation or independent lifecycles. LXC is an
option for infrastructure, not an assumed existing deployment. Support both
Debian and NixOS without forced conversions. Use Just for everyday operations.

## Transition

Use `just app-vm-check <host>` in `proxmox-infra` for a guest change. Never
apply or destroy from an empty, historical or unverified stack. Local state and
variable files did not move with Git. Check the stack-specific runbook, backend,
resource IDs and disk preservation before any proposed reconciliation.
