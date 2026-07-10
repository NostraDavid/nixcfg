{
  config,
  mkHost,
  ...
}: {
  flake.nixosConfigurations.apps = mkHost {
    hostname = "apps";
    module = {main-user, ...}: {
      imports = with config.flake.modules.nixos; [
        ../../servers/apps/hardware-configuration.nix
        proxmox-guest
        selfhosted-apps
      ];

      networking.hostName = "apps";
      users.users.${main-user} = {
        isNormalUser = true;
        extraGroups = ["wheel"];
        openssh.authorizedKeys.keys = [
          "ssh-ed25519 REMOVED david@nixos"
        ];
      };
      system.stateVersion = "25.11";
    };
  };
}
