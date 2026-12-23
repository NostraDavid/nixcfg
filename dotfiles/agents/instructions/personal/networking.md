# Network and routing

Check `infra/network/`, the `proxy` and `certs` guests, and the consuming
service together. Internal DNS uses Pi-hole. For K3s HTTP traffic, follow DNS to
Caddy on the proxy, then Traefik and the selected service. Verify the backend
and certificate chain, not just a successful TLS connection. See
`docs/service-https.md` and `docs/internal-pki.md`. Client trust and server
publication live in separate checkouts.

Read `docs/network-topology.md` in the verified infrastructure checkout for the
measured map of both subnets, their guests and the traffic path. Treat the port
column there as a measurement, not a promise.

Read the private routing examples in `infra/workstations/dotfiles/routes.md`
inside the verified infrastructure checkout.

Verify DNS, TLS coverage and ingress rules for both levels before use. Remove
temporary routes when the PR closes. Keep sessions isolated by host.
