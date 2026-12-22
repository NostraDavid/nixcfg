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
          wispr-flow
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
            ./_security-backports.nix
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

          networking = {
            hostName = "wodan";
            modemmanager.enable = false;
            wireless.enable = lib.mkForce false;
            firewall.allowedTCPPorts = [3773]; # T3 Code
          };
          programs.kde-pim.enable = false;
          programs.thunderbird.enable = lib.mkForce false;
          virtualisation.waydroid.enable = lib.mkForce false;
          virtualisation.podman = {
            enable = lib.mkForce false;
            dockerCompat = lib.mkForce false;
          };

          # Chrome on Linux reads extension installation policies system-wide.
          environment.etc."opt/chrome/policies/managed/firefox-addons.json".source = "${repoRoot}/dotfiles/google-chrome/etc/opt/chrome/policies/managed/firefox-addons.json";

          system.stateVersion = "25.05";

          boot = {
            blacklistedKernelModules = [
              "ahci"
              "ath12k"
              # WCN7850's PCI alias loads this driver and pulls in ath12k.
              "ath12k_wifi7"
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
            # Grant the active local user access before 73-seat-late applies ACLs.
            udev.packages = [
              (stable.writeTextFile {
                name = "nitrokey-3a-mini-bootloader";
                destination = "/lib/udev/rules.d/70-nitrokey-3a-mini.rules";
                text = ''
                  SUBSYSTEM=="tty", KERNEL=="ttyACM*", ATTRS{idVendor}=="20a0", ATTRS{idProduct}=="42e8", TAG+="uaccess"
                '';
              })
            ];
            orca.enable = false;
            openssh.enable = lib.mkForce false;
            xserver.xkb.options = "caps:escape_shifted_compose,lv3:ralt_switch_multikey,compose:ralt,compose:rctrl,mod_led:compose";
          };

          systemd.services = {
            # The initrd-only unit claims the same bus name as the running NetworkManager.
            NetworkManager-initrd.enable = false;

            # Capture the end of the first session booted without the file indexer.
            # A live switch must not arm the old session or repeat writes to EFI.
            wodan-shutdown-trace = {
              description = "Capture one kernel shutdown log in EFI pstore";
              wantedBy = ["multi-user.target"];
              after = ["systemd-pstore.service"];
              unitConfig = {
                ConditionVirtualization = false;
                ConditionPathExists = [
                  "/run/booted-system/etc/systemd/system/wodan-shutdown-trace.service"
                  "!/var/lib/wodan-shutdown-trace/armed"
                ];
              };
              serviceConfig = {
                Type = "oneshot";
                StateDirectory = "wodan-shutdown-trace";
              };
              script = ''
                test "$(cat /sys/module/pstore/parameters/backend)" = efi_pstore
                echo Y > /sys/module/printk/parameters/always_kmsg_dump
                cat /proc/sys/kernel/random/boot_id > "$STATE_DIRECTORY/armed"
              '';
            };
          };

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
