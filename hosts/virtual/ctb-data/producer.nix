{pkgs, ...}: let
  root = "/srv/ctb-data/producer";
  ld = "/run/current-system/sw/share/nix-ld/lib";
in {
  programs.nix-ld.enable = true;

  users.groups.ctb-producer.gid = 994;
  users.users.ctb-producer = {
    isSystemUser = true;
    uid = 996;
    group = "ctb-producer";
    home = root;
    createHome = false;
    hashedPassword = "!";
  };

  # Bootstrap is an operator action; normal starts require its existing marker.
  environment.etc = {
    "ctb/producer/config".source = ./config;
    "ctb/producer/producer.sh".source = ./producer.sh;
    "ctb/producer/checks.py".source = ./checks.py;
  };
  systemd.services.ctb-producer = {
    description = "CTB anonymous public candle producer";
    restartTriggers = [./producer.sh ./checks.py ./config];
    wantedBy = ["multi-user.target"];
    bindsTo = ["srv-ctb\\x2ddata.mount"];
    requires = ["ctb-data-prepare.service"];
    wants = ["network-online.target"];
    after = [
      "srv-ctb\\x2ddata.mount"
      "ctb-data-prepare.service"
      "network-online.target"
    ];
    unitConfig = {
      RequiresMountsFor = "/srv/ctb-data";
      AssertPathIsMountPoint = "/srv/ctb-data";
      AssertPathExists = "${root}/var/bootstrap-v1.ok";
      StartLimitIntervalSec = 300;
      StartLimitBurst = 3;
    };
    environment = {
      TMPDIR = "/run/ctb-producer";
      NIX_LD = "${ld}/ld.so";
      NIX_LD_LIBRARY_PATH = ld;
      LD_LIBRARY_PATH = ld;
    };
    serviceConfig = {
      Type = "exec";
      User = "ctb-producer";
      Group = "ctb-producer";
      WorkingDirectory = root;
      RuntimeDirectory = "ctb-producer";
      RuntimeDirectoryMode = "0700";
      ExecStart = "${pkgs.bash}/bin/bash /etc/ctb/producer/producer.sh run";
      Restart = "on-failure";
      RestartSec = "15s";
      TimeoutStopSec = "90s";
      KillMode = "control-group";
      UMask = "0077";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ReadWritePaths = ["${root}/var"];
      ProtectHome = true;
      PrivateTmp = true;
    };
  };
}
