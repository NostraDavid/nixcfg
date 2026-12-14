# Locate a service

These are guest definitions under `hosts/virtual/`, not live health checks.

| Guest                      | Responsibility                                                          |
| -------------------------- | ----------------------------------------------------------------------- |
| `homepage`                 | Dashboard and service monitoring                                        |
| `proxy`, `certs`           | HTTPS and SSH forwarding; CA and certificate publication                |
| `forgejo`, `woodpecker`    | Git hosting and CI on separate guests                                   |
| `openbao`                  | Service secrets and identity integration                                |
| `nextcloud`                | Native Nextcloud service with local supporting services                 |
| `apps`                     | Huishoudboekje and Recepten services, conditional on installed binaries |
| `k3s`                      | POC, Headlamp and CTB dashboard                                         |
| `ctb-data`, `ctb-keycloak` | CTB producer, Dagster and data serving; CTB sign-in                     |
| `forgejo-lab`              | Local lab only                                                          |

The POC routes for Huishoudboekje and Recepten currently select the same test
service. A responding URL does not establish that the real application is
deployed. Check `features/k3s/` and `docs/k3s-poc.md`.

FreeIPA, Pi-hole and Home Assistant also appear in operational documentation.
Treat `docs/internal-pki-status.md` as dated evidence, not the guest register.
Keep existing placements until a migration is approved.
