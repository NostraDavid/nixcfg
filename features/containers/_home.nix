{
  local,
  stable,
  unstable,
  ...
}: {
  home.packages = [
    local.dockerfile-roast # Opinionated Dockerfile linter
    stable.hadolint # Dockerfile linter
    stable.k9s # Kubernetes terminal client
    unstable.podman-compose # docker-compose alternative
    unstable.podman-desktop # GUI for managing containers
  ];
}
