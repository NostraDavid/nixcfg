{
  den,
  constructors,
  ...
}: {
  den.hosts.x86_64-linux.woodpecker = {
    aspect = den.aspects.host-woodpecker;
    instantiate = constructors.nixos {hostname = "woodpecker";};
  };

  den.aspects.host-woodpecker = {
    includes = [den.aspects.proxmox-guest];
    nixos = {
      lib,
      main-user,
      pkgs,
      unstable,
      utils,
      ...
    }: let
      ci = lib.importJSON ../../../infra/network/woodpecker.json;
      state = "/srv/woodpecker";
      dataDevice = "/dev/disk/by-id/virtio-woodpecker-state";
      dataMount = "srv-woodpecker.mount";
      proxyAddress = "192.168.2.111";
      dnsAddress = "192.168.2.102";
      forgejoUrl = "https://forgejo.powerlan.empire";
      caBundle = "/etc/ssl/certs/ca-certificates.crt";
      initializeDisk = pkgs.writeShellApplication {
        name = "woodpecker-initialize-disk";
        runtimeInputs = [pkgs.util-linux pkgs.e2fsprogs pkgs.diffutils pkgs.coreutils];
        text = builtins.readFile ../../../scripts/lab-initialize-disk.sh;
      };
      onStateDisk = {
        bindsTo = [dataMount];
        requires = ["woodpecker-prepare.service"];
        after = [dataMount "woodpecker-prepare.service"];
        unitConfig.AssertPathIsMountPoint = state;
      };
      jobEgress = pkgs.writeText "woodpecker-job-network.nft" ''
        destroy table ip woodpecker_ci
        table ip woodpecker_ci {
          chain forward {
            type filter hook forward priority -10; policy accept;
            iifname != "ens18" oifname "ens18" jump private_egress
          }
          chain private_egress {
            ip daddr ${proxyAddress} tcp dport 443 return
            ip daddr ${dnsAddress} udp dport 53 return
            ip daddr ${dnsAddress} tcp dport 53 return
            ip daddr { 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16 } reject
          }
        }
      '';
    in {
      networking = {
        hostName = "woodpecker";
        useDHCP = false;
        enableIPv6 = false;
        interfaces.ens18.ipv4.addresses = [
          {
            inherit (ci) address;
            prefixLength = 24;
          }
        ];
        defaultGateway = "192.168.2.1";
        nameservers = [dnsAddress];
        firewall.extraCommands = lib.mkForce ''
          iptables -w -A nixos-fw -s 192.168.2.0/24 -p tcp --dport 22 -j nixos-fw-accept
          iptables -w -A nixos-fw -s ${proxyAddress}/32 -p tcp --dport ${toString ci.backendPort} -j nixos-fw-accept
        '';
      };

      fileSystems = {
        "/" = {
          device = "/dev/disk/by-label/nixos";
          fsType = "ext4";
        };
        ${state} = {
          device = dataDevice;
          fsType = "ext4";
          # A rejected disk must not be modified by systemd-fsck before validation.
          noCheck = true;
          options = ["nofail" "x-systemd.device-timeout=11min"];
        };
      };
      boot = {
        loader.grub.device = lib.mkForce "/dev/vda";
        initrd.availableKernelModules = ["virtio_blk"];
        kernelParams = ["console=ttyS0"];
      };

      services = {
        qemuGuest.enable = true;
        caddy = {
          enable = true;
          dataDir = "${state}/caddy";
          globalConfig = ''
            skip_install_trust
            auto_https disable_redirects
            servers {
              trusted_proxies static ${proxyAddress}/32
              trusted_proxies_strict
            }
          '';
          virtualHosts."https://${ci.backendHostName}:${toString ci.backendPort}" = {
            logFormat = lib.mkForce null;
            extraConfig = ''
              tls internal
              reverse_proxy 127.0.0.1:8000 {
                header_up Host ${ci.hostName}
              }
            '';
          };
        };
        woodpecker-server = {
          enable = true;
          # Upstream requires the sqlite build tag in addition to CGO.
          package = unstable.woodpecker-server.overrideAttrs (old: {
            tags = (old.tags or []) ++ ["sqlite"];
          });
          environmentFile = "${state}/secrets/server.env";
          environment = {
            WOODPECKER_HOST = "https://${ci.hostName}";
            WOODPECKER_SERVER_ADDR = "127.0.0.1:8000";
            WOODPECKER_GRPC_ADDR = "127.0.0.1:9000";
            WOODPECKER_FORGEJO = "true";
            WOODPECKER_FORGEJO_URL = forgejoUrl;
            WOODPECKER_OPEN = "false";
            WOODPECKER_ADMIN = "nostradavid";
            WOODPECKER_DATABASE_DATASOURCE = "${state}/server/woodpecker.sqlite";
          };
        };
        woodpecker-agents.agents.local = {
          enable = true;
          package = unstable.woodpecker-agent;
          extraGroups = ["docker"];
          environmentFile = ["${state}/secrets/agent.env"];
          environment = {
            WOODPECKER_SERVER = "127.0.0.1:9000";
            WOODPECKER_BACKEND = "docker";
            WOODPECKER_BACKEND_DOCKER_VOLUMES = "${caBundle}:${caBundle}:ro";
            WOODPECKER_AGENT_CONFIG_FILE = "${state}/agent/agent.conf";
            WOODPECKER_MAX_WORKFLOWS = "1";
          };
        };
      };

      virtualisation.docker = {
        enable = true;
        daemon.settings = {
          data-root = "${state}/docker";
          # Keep image layers on the data disk as well on fresh Docker installations.
          features.containerd-snapshotter = false;
        };
      };

      systemd.services = {
        woodpecker-data-init = {
          description = "Initialize only the designated empty Woodpecker data disk";
          requiredBy = [dataMount];
          before = [dataMount];
          requires = ["${utils.escapeSystemdPath dataDevice}.device"];
          after = ["${utils.escapeSystemdPath dataDevice}.device"];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "10min";
          };
          script = "exec ${lib.getExe initializeDisk} ${dataDevice} woodpecker-state";
        };
        woodpecker-prepare = {
          description = "Prepare Woodpecker's persistent directories";
          bindsTo = [dataMount];
          after = [dataMount];
          unitConfig.AssertPathIsMountPoint = state;
          path = [pkgs.coreutils];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            install -d -m 0700 ${state}/secrets
            install -d -m 0700 -o woodpecker-server -g woodpecker-server ${state}/server
            install -d -m 0700 -o woodpecker-agent -g woodpecker-agent ${state}/agent
            install -d -m 0700 -o caddy -g caddy ${state}/caddy
          '';
        };
        caddy = onStateDisk;
        woodpecker-server = lib.recursiveUpdate onStateDisk {
          unitConfig.ConditionPathExists = "${state}/secrets/server.env";
          serviceConfig = {
            DynamicUser = lib.mkForce false;
            User = "woodpecker-server";
            Group = "woodpecker-server";
            ReadWritePaths = ["${state}/server"];
          };
        };
        woodpecker-agent-local = lib.recursiveUpdate onStateDisk {
          requires = onStateDisk.requires ++ ["docker.service" "woodpecker-server.service"];
          after = onStateDisk.after ++ ["docker.service" "woodpecker-server.service"];
          unitConfig.ConditionPathExists = [
            "${state}/secrets/server.env"
            "${state}/secrets/agent.env"
          ];
          serviceConfig = {
            DynamicUser = lib.mkForce false;
            PrivateUsers = lib.mkForce false;
            User = "woodpecker-agent";
            Group = "woodpecker-agent";
            ReadWritePaths = ["${state}/agent"];
          };
        };
        woodpecker-job-network = {
          description = "Restrict CI container egress before Docker can start";
          # Replace atomically and leave the rules installed across Docker restarts.
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = [
              "${pkgs.nftables}/bin/nft -f ${jobEgress}"
              "${pkgs.nftables}/bin/nft list chain ip woodpecker_ci forward"
            ];
          };
        };
        docker =
          onStateDisk
          // {
            requires = onStateDisk.requires ++ ["woodpecker-job-network.service"];
            after = onStateDisk.after ++ ["woodpecker-job-network.service"];
          };
      };

      users.groups = {
        woodpecker-agent = {};
        woodpecker-server = {};
      };
      users.users = {
        woodpecker-agent = {
          isSystemUser = true;
          group = "woodpecker-agent";
        };
        woodpecker-server = {
          isSystemUser = true;
          group = "woodpecker-server";
        };
        ${main-user} = {
          isNormalUser = true;
          extraGroups = ["wheel"];
          openssh.authorizedKeys.keys = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDpqILWYPLnnke+4O3dAj61p8p+RghxZhTuP32TP6l07 david@nixos"
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJaTWrJGOvCf4dpAechU1ak3L+cylIrQtnjZsyMk/nSk david@nixos"
          ];
        };
      };
      security.sudo.wheelNeedsPassword = false;
      system.stateVersion = "26.05";
    };
  };
}
