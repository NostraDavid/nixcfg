{
  den,
  constructors,
  ...
}: {
  den.hosts.x86_64-linux.ctb-keycloak = {
    aspect = den.aspects.host-ctb-keycloak;
    instantiate = constructors.nixos {hostname = "ctb-keycloak";};
  };

  den.aspects.host-ctb-keycloak.nixos.imports = [./guest.nix];
}
