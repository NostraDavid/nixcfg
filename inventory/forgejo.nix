{
  den,
  constructors,
  ...
}: {
  den.hosts.x86_64-linux.forgejo = {
    aspect = den.aspects.host-forgejo;
    instantiate = constructors.nixos {
      hostname = "forgejo";
    };
  };

  den.aspects.host-forgejo = {
    includes = with den.aspects; [
      forgejo
      proxmox-guest
    ];
    nixos = {
      lib,
      main-user,
      ...
    }: {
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
        nameservers = [
          "192.0.2.102"
        ];
        firewall.allowedTCPPorts = lib.mkForce [
          2222
        ];
        firewall.extraCommands = lib.mkForce ''
          iptables -w -A nixos-fw -s 192.0.2.0/24 -p tcp --dport 22 -j nixos-fw-accept
          iptables -w -A nixos-fw -s 192.0.2.111/32 -p tcp --dport 8443 -j nixos-fw-accept
        '';
      };
      fileSystems."/" = {
        device = "/dev/disk/by-label/nixos";
        fsType = "ext4";
      };
      boot = {
        loader.grub.device = lib.mkForce "/dev/vda";
        initrd.availableKernelModules = [
          "virtio_blk"
        ];
        kernelParams = [
          "console=ttyS0"
        ];
      };
      services = {
        qemuGuest.enable = true;
        forgejo.settings.server.HTTP_ADDR = lib.mkForce "127.0.0.1";
        forgejo.settings."cron.sync_external_users" = {
          ENABLED = true;
          RUN_AT_START = true;
          SCHEDULE = "@every 1h";
        };
        caddy = {
          enable = true;
          dataDir = "/srv/forgejo/caddy";
          globalConfig = ''
            skip_install_trust
            servers {
              trusted_proxies static 192.0.2.111/32
              trusted_proxies_strict
            }
            pki {
              ca backend {
                name "Forgejo Backend CA"
              }
            }
          '';
          virtualHosts."forgejo-backend.example.invalid:8443".extraConfig = ''
            tls {
              issuer internal {
                ca backend
              }
            }
            reverse_proxy 127.0.0.1:3000
          '';
        };
      };
      nixcfg.forgejo = {
        enable = true;
        domain = "forgejo.example.invalid";
        rootUrl = "https://forgejo.example.invalid/";
        adminEmail = "david@forgejo.lab.invalid";
      };

      systemd.tmpfiles.rules = [
        "d /srv/forgejo/caddy 0700 caddy caddy -"
      ];
      systemd.services.caddy = {
        requires = [
          "forgejo-data-directories.service"
          "srv-forgejo.mount"
        ];
        after = [
          "forgejo-data-directories.service"
          "srv-forgejo.mount"
        ];
        unitConfig.AssertPathIsMountPoint = "/srv/forgejo";
      };

      users.users.${main-user} = {
        isNormalUser = true;
        extraGroups = [
          "wheel"
        ];
        openssh.authorizedKeys.keys = [
          "ssh-ed25519 REMOVED david@nixos"
          "ssh-ed25519 REMOVED david@nixos"
        ];
      };
      security.sudo.wheelNeedsPassword = false;
      fileSystems."/srv/forgejo" = {
        device = "/dev/disk/by-label/forgejo-state";
        fsType = "ext4";
        options = [
          "nofail"
          "x-systemd.device-timeout=11min"
        ];
      };
      system.stateVersion = "26.05";
    };
  };
}
