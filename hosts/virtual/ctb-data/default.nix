{
  constructors,
  den,
  inputs,
  ...
}: {
  den.hosts.x86_64-linux.ctb-data = {
    aspect = den.aspects.host-ctb-data;
    instantiate = constructors.nixos {
      hostname = "ctb-data";
      nixpkgs = inputs.nixpkgs-ctb-data;
    };
  };

  den.aspects.host-ctb-data.nixos = {
    lib,
    pkgs,
    ...
  }: let
    ctb = lib.importJSON ../../../infra/network/ctb.json;
  in {
    imports = [
      ./dagster-edge.nix
      ./dagster-view.nix
      ./nfs.nix
      ./producer.nix
      ./publish.nix
      ./serving.nix
    ];

    boot = {
      loader.grub = {
        enable = true;
        device = "/dev/vda";
      };
      initrd.availableKernelModules = ["virtio_pci" "virtio_blk"];
      kernelParams = ["console=tty0" "console=ttyS0,115200n8"];
    };
    fileSystems."/" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "ext4";
    };

    networking = {
      hostName = "ctb-data";
      useDHCP = false;
      interfaces.ens18.ipv4.addresses = [
        {
          address = ctb.dataAddress;
          prefixLength = 24;
        }
      ];
      defaultGateway = {
        address = "192.168.2.1";
        interface = "ens18";
      };
      nameservers = ["192.168.2.102"];
      firewall.extraInputRules = lib.mkAfter ''
        ip saddr 192.168.2.102 tcp dport 22 accept
      '';
    };

    services = {
      ctb-data-vm = {
        enable = true;
        device = "/dev/disk/by-uuid/${ctb.dataVolumeUuid}";
        k3sNodeIPv4 = ["192.168.2.106"];
      };
      qemuGuest.enable = true;
      openssh = {
        enable = true;
        openFirewall = false;
        settings = {
          AllowUsers = ["david"];
          KbdInteractiveAuthentication = false;
          PasswordAuthentication = false;
          PermitRootLogin = "no";
        };
      };
    };
    users.users.david = {
      isNormalUser = true;
      extraGroups = ["wheel"];
      openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDpqILWYPLnnke+4O3dAj61p8p+RghxZhTuP32TP6l07 david@nixos"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJaTWrJGOvCf4dpAechU1ak3L+cylIrQtnjZsyMk/nSk david@nixos"
      ];
    };
    security.sudo.wheelNeedsPassword = false;
    environment.systemPackages = [pkgs.nfs-utils pkgs.nftables pkgs.python3];
    system.stateVersion = "26.05";
  };
}
