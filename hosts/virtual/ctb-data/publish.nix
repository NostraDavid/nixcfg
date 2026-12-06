{lib, ...}: let
  ctb = lib.importJSON ../../../infra/network/ctb.json;
  root = "/srv/ctb-data";
  release = "/opt/ctb/releases/64af64e87779291f883deae254dda1f94a8a1d0d";
in
  assert ctb.dashboardLiveExport == "ctb-dashboard-live"; {
    systemd.services.ctb-snapshot-publish = {
      description = "Publish verified public candles to the stable CTB export";
      requires = ["ctb-data-prepare.service" "srv-ctb\\x2ddata.mount"];
      after = ["ctb-data-prepare.service" "srv-ctb\\x2ddata.mount"];
      unitConfig.AssertPathIsMountPoint = root;
      environment = {
        LD_LIBRARY_PATH = "/run/current-system/sw/share/nix-ld/lib";
        OTEL_SDK_DISABLED = "true";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${release}/dagster-runtime/.venv/bin/python -IB ${./publish.py} --uuid ${ctb.dataVolumeUuid} --seed ${ctb.dashboardSnapshot}";
        TimeoutStartSec = "150s";
        UMask = "0077";
        ProtectSystem = "strict";
        ProtectHome = true;
        NoNewPrivileges = true;
        PrivateNetwork = true;
        PrivateTmp = true;
        # A single writable mount keeps promotion renames on one mount ID.
        ReadWritePaths = [root];
        ReadOnlyPaths = ["${root}/producer" "${root}/snapshots/${ctb.dashboardSnapshot}"];
      };
    };
    systemd.timers.ctb-snapshot-publish = {
      description = "Advance the CTB public candle export every two minutes";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "*-*-* *:0/2:15";
        AccuracySec = "5s";
        Persistent = true;
      };
    };
  }
