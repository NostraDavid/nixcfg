{
  den,
  constructors,
  inputs,
  ...
}: {
  den.hosts.x86_64-linux.frigg = {
    aspect = den.aspects.host-frigg;
    instantiate = constructors.nixos {
      hostname = "frigg";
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

  den.aspects.host-frigg = {
    includes = with den.aspects; [
      codex-browser
      kde-workstation
      laptop
      wireguard-gui
      wispr-flow
    ];
    nixos = {
      inputs,
      lib,
      ...
    }: {
      imports = [
        ./hardware-configuration.nix
        inputs.nixos-hardware.nixosModules.lenovo-thinkpad-t14-amd-gen1
      ];

      nix.settings = {
        cores = lib.mkForce 4;
        max-jobs = lib.mkForce 2;
      };
      systemd.services.nix-daemon.serviceConfig.CPUQuota = "400%";

      networking.hostName = "frigg";
      networking.firewall.allowedTCPPorts = [3773]; # T3 Code

      system.stateVersion = "25.05";
      fileSystems."/media/usb" = {
        device = "/dev/disk/by-uuid/a0ff5645-3695-4a32-9917-51d98d453d21";
        fsType = "vfat";
        options = [
          "nofail"
          "x-systemd.automount"
        ];
      };
    };
    homeManager = {
      config,
      repoRoot,
      local,
      stable,
      ...
    }: {
      imports = [
        # These integrations declare options; host features select their settings.
        inputs.plasma-manager.homeModules.plasma-manager
        inputs.codex-desktop-linux.homeManagerModules.default
      ];
      systemd.user.services.t3-wodan = {
        Unit.Description = "Forward the local T3 Code connection to Wodan over SSH";
        Service = {
          ExecStart = builtins.concatStringsSep " " [
            "${stable.openssh}/bin/ssh -NT"
            "-o BatchMode=yes -o StrictHostKeyChecking=yes"
            "-o ExitOnForwardFailure=yes -o ConnectTimeout=10"
            "-o ServerAliveInterval=15 -o ServerAliveCountMax=3"
            "-L 127.0.0.1:13773:127.0.0.1:3773 t3-wodan"
          ];
          Restart = "always";
          RestartSec = 15;
        };
        Install.WantedBy = ["default.target"];
      };
      programs = {
        home-manager.enable = true;
        google-chrome = {
          enable = true;
          package = stable.google-chrome;
        };
      };
      home = {
        username = "david";
        homeDirectory = "/home/david";
        file.".ssh/config".source = config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/openssh/frigg/.ssh/config";
        stateVersion = "25.05";
        packages = [
          local.chatgpt
          local.t3code
        ];
      };
    };
  };
}
