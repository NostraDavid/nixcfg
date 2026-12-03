{
  den,
  constructors,
  inputs,
  ...
}: {
  den = {
    hosts.x86_64-linux.wodan = {
      aspect = den.aspects.host-wodan;
      instantiate = constructors.nixos {
        hostname = "wodan";
        homeManager = true;
      };
      users.david = {
        classes = [
          "homeManager"
        ];
        aspect.includes = [
          den.batteries.host-aspects
        ];
      };
    };

    aspects = {
      host-wodan = {
        includes = with den.aspects; [
          full-workstation
          nvidia-workstation
          proxmox-lab-host
          openbao-backup
          pihole-tls
          wireguard-gui
          wodan
        ];
        nixos = {
          inputs,
          lib,
          repoRoot,
          stable,
          ...
        }: {
          imports = [
            ./hardware-configuration.nix
            ({
              config,
              lib,
              pkgs,
              ...
            }:
              import (inputs.nixos-vex + "/modules") {
                inherit lib pkgs;
                # VEX sees the Home Manager packages behind home-manager-path;
                # this view does not add them to the actual system profile.
                config = lib.recursiveUpdate config {
                  environment.systemPackages =
                    config.environment.systemPackages
                    ++ lib.concatMap (user: user.home.packages) (lib.attrValues config.home-manager.users);
                };
              })
          ];

          nixosVex.strict = false;

          networking.hostName = "wodan";
          nixpkgs.overlays = lib.mkAfter [
            (_final: prev: {espeak-ng = prev.espeak-ng.override {mbrolaSupport = false;};})
          ];
          programs.kde-pim.enable = false;
          programs.thunderbird.enable = lib.mkForce false;
          virtualisation.podman = {
            enable = lib.mkForce false;
            dockerCompat = lib.mkForce false;
          };
          networking.firewall.allowedTCPPorts = [3773]; # T3 Code

          # Chrome on Linux reads extension installation policies system-wide.
          environment.etc."opt/chrome/policies/managed/firefox-addons.json".source = "${repoRoot}/dotfiles/google-chrome/etc/opt/chrome/policies/managed/firefox-addons.json";

          system.stateVersion = "25.05";

          boot = {
            blacklistedKernelModules = [
              "ahci"
              "ath12k"
              "battery"
              "btusb"
              "jfs"
              "mac_hid"
              "thunderbolt"
            ];
            # JFS is unused; block explicit loads as well as filesystem autoloading.
            extraModprobeConfig = ''
              install jfs ${stable.coreutils}/bin/false
            '';
            kernel.sysctl."fs.inotify.max_user_watches" = 33554432;
          };

          services = {
            displayManager.defaultSession = lib.mkForce "plasmax11";
            orca.enable = false;
            openssh.enable = lib.mkForce false;
            xserver.xkb.options = "caps:escape_shifted_compose,lv3:ralt_switch_multikey,compose:ralt,compose:rctrl,mod_led:compose";
            xrdp = {
              enable = true;
              defaultWindowManager = "startplasma-x11";
              openFirewall = true;
            };
          };

          # The initrd-only unit claims the same bus name as the running NetworkManager.
          systemd.services.NetworkManager-initrd.enable = false;
          systemd.user.services = {
            # dbus-broker v37 can disable SIGHUP reloads after inotify exhaustion.
            dbus-broker.serviceConfig = {
              Type = "notify";
              ExecReload = "${stable.systemd}/bin/busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig";
            };
            legcord = {
              enable = true;
              after = [
                "network.target"
              ];
              description = "Legcord Discord Client";
              serviceConfig = {
                Type = "simple";
                ExecStart = "${stable.legcord}/bin/legcord";
              };
            };
          };

          # Firefox audio processes reach RTKit's default of 15 alongside PipeWire.
          security.rtkit.args = ["--processes-per-user-max=24"];
          security.pki.certificateFiles = [
            ./certs/pihole.crt
            ./certs/proxmox.crt
          ];
        };
        homeManager = {
          imports = [
            # These integrations declare options; host features select their settings.
            inputs.plasma-manager.homeModules.plasma-manager
            inputs.codex-desktop-linux.homeManagerModules.default
          ];
          programs.home-manager.enable = true;
          home = {
            username = "david";
            homeDirectory = "/home/david";
            stateVersion = "25.05";
          };
        };
      };
      wodan = {
        includes = [
          den.aspects.codex-browser
        ];
        homeManager = import ./_home.nix;
      };
      proxmox-lab-host.nixos = import ./_proxmox-lab-host.nix;
    };
  };
}
