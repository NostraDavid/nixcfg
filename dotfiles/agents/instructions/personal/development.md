# Application development and delivery

Application repositories own source, dependencies, tests, builds, CI and
migrations. Keep builds reproducible without requiring Nix. `proxmox-infra` owns
deployment configuration, service integration and desired versions. Use Forgejo
and Woodpecker where available. Confirm that the project's CI, registry and
release path exist before relying on them.

## Target workflow, not an existing deployment guarantee

- Publish OCI images after successful builds. Only trusted internal PRs qualify
  for automated previews. Give each PR an isolated namespace in the shared
  cluster with quotas, restricted networking and synthetic data. Trusted
  automation updates `previews` only for the open PR's current head.
- On close or merge, remove routes, namespace, credentials and test schema.
  Leave no idle test workload. A successful post-merge `master` build releases
  to `prd`; there is no shared `dev` or `acc` environment.
- Flux Image Automation records eligible production digests in Git. Flux
  reconciles the desired state. Use rolling upgrades, readiness checks and
  HelmRelease rollback. On failure, prevent reselection of the bad image and
  restore the known-good digest in Git as well as the running release.
- Inspect status and logs through Headlamp with the Flux plugin. Make
  configuration changes through Git, not the dashboard.
