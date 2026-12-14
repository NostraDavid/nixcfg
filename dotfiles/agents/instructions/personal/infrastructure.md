# Personal infrastructure

Use this index only for confirmed personal projects. Read
[conventions](conventions.md) and the entries relevant to the task:

- [Machines](machines.md): choose a workstation, lab or management host.
- [Virtualization](virtualization.md): place a workload or change a guest.
- [Applications](applications.md): locate a service and its dependencies.
- [Networking](networking.md): DNS, routing, SSH, ingress, TLS or preview URLs.
- [Identity](identity.md): sign-in, service credentials and secret rotation.
- [Storage](storage.md): persistence, databases, migrations, backup and
  recovery.
- [Development](development.md): project setup, CI, packaging and releases.

## Find the authoritative checkout

Prefer the active checkout for the relevant repository. Usual locations:

- `~/dev/NostraDavid/nixcfg/trunk`: workstations and live dotfiles.
- `~/dev/Thaumatorium/proxmox-infra/trunk`: Proxmox guests, provisioning, shared
  service configuration and deployment instructions.
- The application repository: source, build, tests and database migrations.

Verify ownership and read each repository's `AGENTS.md` before using it. If a
checkout is absent, state what cannot be verified. Do not silently use an old
workstation copy of the infrastructure. Paths in the topic guides refer to
`proxmox-infra` unless otherwise qualified.

## Current versus target

Read `hosts/default.nix`, the selected guest and its features for current
declarations. Consult `docs/adr/README.md` and
`docs/proxmox-infra-architecture.md` for decisions and proposed changes. The
repository split moved source files, not live services or state. A target design
is not an installed capability.
