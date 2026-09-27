{
  config,
  mkHost,
  ...
}: {
  flake.nixosConfigurations.forgejo = mkHost {
    hostname = "forgejo";
    module = {
      lib,
      main-user,
      ...
    }: {
      imports = [
        config.flake.modules.nixos.proxmox-guest
        ../forgejo.nix
      ];

      networking = {
        hostName = "forgejo";
        useDHCP = false;
        interfaces.ens18.ipv4.addresses = [
          {
            address = "192.0.2.110";
            prefixLength = 24;
          }
        ];
        defaultGateway = "192.0.2.1";
        nameservers = ["192.0.2.102"];
        firewall.allowedTCPPorts = lib.mkForce [2222];
      };
      fileSystems."/" = {
        device = "/dev/disk/by-label/nixos";
        fsType = "ext4";
      };
      boot = {
        loader.grub.device = lib.mkForce "/dev/vda";
        initrd.availableKernelModules = ["virtio_blk"];
        kernelParams = ["console=ttyS0"];
      };
      services = {
        qemuGuest.enable = true;
        forgejo.settings.server.HTTP_ADDR = lib.mkForce "127.0.0.1";
        caddy = {
          enable = true;
          dataDir = "/srv/forgejo/caddy";
          globalConfig = "skip_install_trust";
          virtualHosts."forgejo.lab.invalid".extraConfig = ''
            tls internal
            reverse_proxy 127.0.0.1:3000
          '';
        };
      };

      nixcfg.forgejo = {
        enable = true;
        domain = "forgejo.lab.invalid";
        rootUrl = "https://forgejo.lab.invalid/";
        adminEmail = "david@forgejo.lab.invalid";
      };

      systemd.tmpfiles.rules = [
        "d /srv/forgejo/caddy 0700 caddy caddy -"
      ];
      systemd.services.caddy = {
        requires = ["srv-forgejo.mount" "forgejo-data-directories.service"];
        after = ["srv-forgejo.mount" "forgejo-data-directories.service"];
        unitConfig.AssertPathIsMountPoint = "/srv/forgejo";
      };

      users.users.${main-user} = {
        isNormalUser = true;
        extraGroups = ["wheel"];
        openssh.authorizedKeys.keys = [
          "ssh-ed25519 REMOVED david@nixos"
          "ssh-ed25519 REMOVED david@nixos"
        ];
      };
      security.sudo.wheelNeedsPassword = false;
      system.stateVersion = "26.05";
    };
  };
}
