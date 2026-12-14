# Network and routing

Check `infra/network/`, the `proxy` and `certs` guests, and the consuming
service together. Internal DNS uses Pi-hole. For K3s HTTP traffic, follow DNS to
Caddy on the proxy, then Traefik and the selected service. Verify the backend
and certificate chain, not just a successful TLS connection. See
`docs/service-https.md` and `docs/internal-pki.md`. Client trust and server
publication live in separate checkouts.

## Target routes for our own apps

- Production: `<app>.apps.example.invalid`.
- Per-PR test: `<app>-pr<number>.tst.apps.example.invalid`.
- Shortcut: `<app>.tst.apps.example.invalid` temporarily redirects to the newest
  healthy preview of an open PR. Fall back to the next healthy one or report
  that no preview exists. Never send test traffic to production.

Verify DNS, TLS coverage and ingress rules for both levels before use. Remove
temporary routes when the PR closes. Keep sessions isolated by host.
