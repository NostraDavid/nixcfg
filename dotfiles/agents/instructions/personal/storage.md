# Persistence and recovery

## Current

Check the guest's data mounts separately from its replaceable OS disk. The
`apps` VM has separate databases for Huishoudboekje and Recepten. CTB's
TimescaleDB read model is distinct from its producer and dashboard exports.
Infrastructure services such as Forgejo, Keycloak and Nextcloud keep their own
databases. K3s SQLite stores cluster state, not app data.

## Target for self-developed apps

Use a standalone PostgreSQL VM outside K3s. Use `prd` with a schema per app and
`tst` with a disposable schema per PR. Isolate permissions and search paths;
separate application and migration roles. Seed synthetic test data reproducibly.
Keep development local.

Use one supported server major (18 is a candidate). Validate driver and
TimescaleDB compatibility. Extensions are database-wide; a conflicting server
major needs a separate instance. Apply expand-contract migrations to preserve
compatibility with the previous app release.

## Recovery gate

Require encrypted off-host backups, continuous WAL archiving and tested restores
before production cutover. Physical backups include `tst`; do not create
separate preview backups. Base backup cadence and retention remain open. Verify
restoration of app data and cluster state independently.
