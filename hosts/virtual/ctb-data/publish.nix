{lib, ...}: let
  ctb = lib.importJSON ../../../infra/network/ctb.json;
  root = "/srv/ctb-data";
  release = "/opt/ctb/releases/${ctb.producerRevision}";
  source = ./.;
in
  assert ctb.dashboardLiveExport == "ctb-dashboard-live"; {
    systemd.services = {
      ctb-snapshot-publish = {
        description = "Publish verified public market data to the stable CTB export";
        requires = ["ctb-data-prepare.service" "srv-ctb\\x2ddata.mount"];
        after = ["ctb-data-prepare.service" "srv-ctb\\x2ddata.mount"];
        unitConfig.AssertPathIsMountPoint = root;
        environment = {
          LD_LIBRARY_PATH = "/run/current-system/sw/share/nix-ld/lib";
          OTEL_SDK_DISABLED = "true";
        };
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${release}/dagster-runtime/.venv/bin/python -IB ${source}/publish.py --uuid ${ctb.dataVolumeUuid} --seed ${ctb.dashboardSnapshot} --native-daily-config ${./native-daily/cohort.json}";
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
      ctb-dashboard-view-state = {
        description = "Publish verified CTB public coverage, history and trade read views";
        requires = ["ctb-data-prepare.service" "srv-ctb\\x2ddata.mount"];
        after = ["ctb-data-prepare.service" "srv-ctb\\x2ddata.mount" "ctb-snapshot-publish.service"];
        unitConfig.AssertPathIsMountPoint = root;
        environment = {
          LD_LIBRARY_PATH = "/run/current-system/sw/share/nix-ld/lib";
          OTEL_SDK_DISABLED = "true";
        };
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${release}/dagster-runtime/.venv/bin/python -EsB ${source}/publish_view_state.py --uuid ${ctb.dataVolumeUuid} --trade-day ${ctb.dashboardPublicTradeDay}";
          TimeoutStartSec = "90s";
          UMask = "0077";
          ProtectSystem = "strict";
          ProtectHome = true;
          NoNewPrivileges = true;
          PrivateNetwork = true;
          PrivateTmp = true;
          ReadWritePaths = [root];
          ReadOnlyPaths = ["${root}/producer" "${root}/snapshots/${ctb.dashboardSnapshot}"];
        };
      };
    };
    systemd.timers = {
      ctb-snapshot-publish = {
        description = "Advance the CTB public candle export every two minutes";
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "*-*-* *:0/2:15";
          AccuracySec = "5s";
          Persistent = true;
        };
      };
      ctb-dashboard-view-state = {
        description = "Refresh public status and trade read views after candle publication";
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "*-*-* *:0/2:45";
          AccuracySec = "5s";
          Persistent = true;
        };
      };
    };
  }
