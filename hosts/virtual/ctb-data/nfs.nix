# From CTB 64af64e87779291f883deae254dda1f94a8a1d0d, deploy/data-vm/default.nix.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.ctb-data-vm;
  mountPoint = "/srv/ctb-data";
  snapshots = "${mountPoint}/snapshots";
  incoming = "${mountPoint}/incoming";
  mountUnit = "srv-ctb\\x2ddata.mount";
  prepareUnit = "ctb-data-prepare.service";
  octet = "(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]|[0-9])";
  nodes = lib.unique cfg.k3sNodeIPv4;
  nodeSet = "{ ${lib.concatStringsSep ", " nodes} }";
  onDataMount = {
    bindsTo = [mountUnit];
    after = [mountUnit];
    unitConfig.AssertPathIsMountPoint = mountPoint;
  };
  afterPreparation = lib.recursiveUpdate onDataMount {
    requires = [prepareUnit];
    after = [
      mountUnit
      prepareUnit
    ];
  };
in {
  options.services.ctb-data-vm = {
    enable = lib.mkEnableOption "the CTB public snapshot NFS server";
    device = lib.mkOption {
      type = lib.types.strMatching "/dev/disk/by-uuid/[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}";
      description = "UUID device path for a separate, preformatted ext4 filesystem.";
    };
    k3sNodeIPv4 = lib.mkOption {
      type = lib.types.nonEmptyListOf (lib.types.strMatching "${octet}([.]${octet}){3}");
      description = "Individual K3s node IPv4 source addresses as seen by this VM.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = (config.fileSystems."/".device or null) != cfg.device;
        message = "services.ctb-data-vm.device must be distinct from the root filesystem.";
      }
      {
        assertion = !(lib.any (ip: ip == "0.0.0.0" || ip == "255.255.255.255") nodes);
        message = "services.ctb-data-vm.k3sNodeIPv4 must list individual K3s node addresses.";
      }
    ];

    fileSystems.${mountPoint} = {
      inherit (cfg) device;
      fsType = "ext4";
      autoFormat = false;
      options = [
        "noexec"
        "nosuid"
        "nodev"
        "nofail"
        "x-systemd.device-bound"
      ];
    };

    systemd.services = {
      ctb-data-prepare =
        onDataMount
        // {
          description = "Prepare CTB snapshot and staging directories";
          path = [
            pkgs.coreutils
            pkgs.util-linux
          ];
          serviceConfig.Type = "oneshot";
          serviceConfig.RemainAfterExit = true;
          script = ''
            if ! dataDevice=$(findmnt -rn -o MAJ:MIN -M ${mountPoint} -S ${cfg.device} -t ext4 -O noexec,nosuid,nodev); then
              echo "The configured ext4 data disk is not mounted at ${mountPoint} with noexec,nosuid,nodev." >&2
              exit 1
            fi
            rootDevice=$(findmnt -rn -o MAJ:MIN -M /)
            if [ "$dataDevice" = "$rootDevice" ]; then
              echo "The CTB data filesystem must be distinct from the root filesystem." >&2
              exit 1
            fi

            for dir in ${snapshots} ${incoming}; do
              if [ -L "$dir" ] || mountpoint -q "$dir"; then
                echo "$dir must be a directory on the CTB data filesystem." >&2
                exit 1
              fi
            done

            install -d -o root -g root -m 0755 ${snapshots}
            install -d -o root -g root -m 0700 ${incoming}
          '';
        };
      rpc-statd.enable = false;
      rpc-statd-notify.enable = false;
      nfs-mountd = afterPreparation;
      nfs-server =
        afterPreparation
        // {
          bindsTo = [
            mountUnit
            "nftables.service"
          ];
          after = afterPreparation.after ++ ["nftables.service"];
          restartTriggers = [config.environment.etc.exports.source];
          serviceConfig.ExecStartPre = [
            ""
            "${pkgs.nfs-utils}/bin/exportfs -r"
          ];
        };
    };

    services.nfs = {
      server = {
        enable = true;
        createMountPoints = false;
        exports = {
          ${snapshots} = lib.genAttrs nodes (_: [
            "ro"
            "fsid=0"
            "all_squash"
            "anonuid=10001"
            "anongid=10001"
            "subtree_check"
            "mountpoint=${mountPoint}"
          ]);
        };
      };
      settings.nfsd = {
        vers2 = false;
        vers3 = false;
        vers4 = true;
        rdma = false;
        udp = false;
        tcp = true;
        port = 2049;
      };
    };

    # NFSv4 on this dedicated VM does not require the legacy RPC listeners.
    services.rpcbind.enable = lib.mkForce false;

    networking.firewall = {
      enable = true;
      extraInputRules = "ip saddr ${nodeSet} tcp dport 2049 accept";
    };
    networking.nftables = {
      enable = true;
      tables.ctb-data-nfs = {
        family = "inet";
        # Reject other traffic to this port even on a trusted interface.
        content = ''
          chain input {
            type filter hook input priority filter - 1; policy accept;
            ip saddr ${nodeSet} tcp dport 2049 return
            tcp dport 2049 drop
            udp dport 2049 drop
          }
        '';
      };
    };
  };
}
