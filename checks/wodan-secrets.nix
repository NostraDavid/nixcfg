# Build the same Home Manager installer as Wodan against a disposable home.
let
  flake = builtins.getFlake (toString ../.);
  pkgs = flake.legacyPackages.x86_64-linux;
  home = builtins.getEnv "SECRETS_TEST_HOME";
  test = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = {
      inherit (flake) inputs;
      inherit (pkgs) unstable;
    };
    modules = [
      ../features/openbao-backup/_secrets.nix
      {
        home = {
          username = "fixture";
          homeDirectory = home;
          stateVersion = "25.05";
        };
      }
    ];
  };
  inherit (test.config) sops;
  unit = test.config.systemd.user.services.sops-nix;
in
  assert home != "" && home != builtins.getEnv "HOME";
  assert sops.secrets.openbao-maintenance.path == "${home}/.ssh/openbao-maintenance";
  assert sops.age.keyFile == "${home}/.config/nixcfg/age/wodan.txt";
  assert unit.Unit.ConditionPathExists == "${home}/.local/state/nixcfg/secrets/openbao-maintenance.enc";
    pkgs.writeShellScript "install-test-secret" ''
      exec ${builtins.head unit.Service.ExecStart}
    ''
