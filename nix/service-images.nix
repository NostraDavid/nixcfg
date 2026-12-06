{
  self,
  inputs,
  ...
}: {
  perSystem = {
    pkgs,
    lib,
    ...
  }: let
    ctbImage = nixpkgs: name: let
      host = self.nixosConfigurations.${name};
    in
      import "${nixpkgs}/nixos/lib/make-disk-image.nix" {
        inherit name;
        inherit (host) config pkgs;
        inherit (host.pkgs) lib;
        format = "qcow2";
        diskSize = 32 * 1024;
        partitionTableType = "legacy";
      };
  in {
    packages = {
      ctb-data-image = ctbImage inputs.nixpkgs-ctb-data "ctb-data";
      ctb-keycloak-image = ctbImage inputs.nixpkgs "ctb-keycloak";
      k3s-image = import "${inputs.nixpkgs}/nixos/lib/make-disk-image.nix" {
        inherit pkgs lib;
        config = self.nixosConfigurations.k3s.config;
        name = "k3s";
        format = "qcow2";
        diskSize = 32 * 1024;
        partitionTableType = "legacy";
      };
      certs-image = import "${inputs.nixpkgs}/nixos/lib/make-disk-image.nix" {
        inherit pkgs lib;
        config = self.nixosConfigurations.certs.config;
        name = "certs";
        format = "qcow2";
        diskSize = 16 * 1024;
        partitionTableType = "legacy";
      };
      homepage-image = import "${inputs.nixpkgs}/nixos/lib/make-disk-image.nix" {
        inherit pkgs lib;
        config = self.nixosConfigurations.homepage.config;
        name = "homepage";
        format = "qcow2";
        diskSize = 16 * 1024;
        partitionTableType = "legacy";
      };
      woodpecker-image = import "${inputs.nixpkgs}/nixos/lib/make-disk-image.nix" {
        inherit pkgs lib;
        config = self.nixosConfigurations.woodpecker.config;
        name = "woodpecker";
        format = "qcow2";
        diskSize = 16 * 1024;
        partitionTableType = "legacy";
      };
    };
    checks.woodpecker-architecture = let
      architecture = import ../checks/architecture.nix {flake = self;};
    in
      assert architecture.woodpecker;
        pkgs.writeText "woodpecker-architecture-check" "true";
  };
}
