# Identity and secrets

Start with `infra/freeipa/policy.toml` and `docs/freeipa-access.md` for team and
administrator rights. Reuse FreeIPA identities. CTB uses Keycloak; Headlamp uses
OpenBao OIDC backed by FreeIPA. Check the service's actual provider before
adding a client or defining claims.

For new workloads, follow the OpenBao pattern in `docs/k3s-poc.md` and
`docs/openbao.md`: bind a short-lived identity to the intended service account
and namespace, grant only the required secret paths, and keep secret values out
of source, images, logs and build outputs.

Give each trusted preview its own disposable credentials. Never expose
production access or infrastructure write credentials to PR code. Prefer dynamic
database credentials or rotate them when dynamic access is unavailable. Revoke
preview access during cleanup.

Headlamp currently allows limited operations in `apps-poc`. The target is
read-only status, metrics and logs, enforced by Kubernetes RBAC without Secret
access, terminals, scaling or other mutations. See `docs/k3s-dashboard.md`.
