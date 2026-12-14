let
  flake = builtins.getFlake (toString ../.);
  inherit (flake.inputs.nixpkgs) lib;
  drvPaths = lib.mapAttrs (_: package: package.drvPath);
in {
  nixos = lib.mapAttrs (_: host: host.config.system.build.toplevel.drvPath) flake.nixosConfigurations;
  darwin = lib.mapAttrs (_: host: host.config.system.build.toplevel.drvPath) flake.darwinConfigurations;
  packages = drvPaths flake.packages.x86_64-linux;
  checks = drvPaths flake.checks.x86_64-linux;
}
