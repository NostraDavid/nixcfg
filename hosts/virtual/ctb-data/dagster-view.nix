{lib, ...}: let
  ctb = lib.importJSON ../../../infra/network/ctb.json;
  revision = "64af64e87779291f883deae254dda1f94a8a1d0d";
  release = "/opt/ctb/releases/${revision}";
  packages = "/opt/ctb/dagster-view/${revision}/site-packages";
  root = "/srv/ctb-data/producer";
  dagsterHome = "${root}/var/dagster";
  workspace = "${root}/dagster-runtime/workspace.yaml";
  runtime = "/run/ctb-dagster-view";
  ld = "/run/current-system/sw/share/nix-ld/lib";
in {
  config = lib.mkIf (ctb.dagsterDashboardEnabled or false) {
    systemd.services.ctb-dagster-view = {
      description = "CTB Dagster read-only UI";
      wantedBy = ["multi-user.target"];
      bindsTo = ["srv-ctb\\x2ddata.mount"];
      after = ["srv-ctb\\x2ddata.mount"];
      unitConfig = {
        AssertPathIsMountPoint = "/srv/ctb-data";
        AssertPathExists = [
          "${packages}/bin/dagster-webserver"
          "${dagsterHome}/dagster.yaml"
          workspace
        ];
        StartLimitIntervalSec = 300;
        StartLimitBurst = 3;
      };
      environment = {
        HOME = runtime;
        TMPDIR = runtime;
        CTB_PROJECT_ROOT = root;
        DAGSTER_HOME = dagsterHome;
        DAGSTER_DISABLE_TELEMETRY = "1";
        CTB_TRACE_EXPORT = "0";
        OTEL_SDK_DISABLED = "true";
        PYTHONPATH = packages;
        PYTHONNOUSERSITE = "1";
        PYTHONDONTWRITEBYTECODE = "1";
        PYTHONSAFEPATH = "1";
        NIX_LD = "${ld}/ld.so";
        NIX_LD_LIBRARY_PATH = ld;
        LD_LIBRARY_PATH = ld;
      };
      serviceConfig = {
        Type = "exec";
        User = "ctb-producer";
        Group = "ctb-producer";
        WorkingDirectory = root;
        RuntimeDirectory = "ctb-dagster-view";
        RuntimeDirectoryMode = "0700";
        ExecStart = "${release}/dagster-runtime/.venv/bin/python -PsB ${packages}/bin/dagster-webserver --host 127.0.0.1 --port 3000 --read-only --path-prefix /dagster -w ${workspace}";
        Restart = "on-failure";
        RestartSec = "15s";
        TimeoutStopSec = "30s";
        KillMode = "control-group";
        UMask = "0077";
        UnsetEnvironment = ["PYTHONHOME" "VIRTUAL_ENV"];

        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        # The producer and viewer share the UID required by the 0700 state directory.
        PrivatePIDs = true;
        TemporaryFileSystem = "/srv/ctb-data:ro";
        BindPaths = [dagsterHome];
        BindReadOnlyPaths = [workspace "${dagsterHome}/dagster.yaml"];
        ReadWritePaths = [dagsterHome];
        InaccessiblePaths = ["-/opt/ctb/producer-ops" "-/run/ctb-producer" "-/run/credentials"];

        RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
        CPUQuota = "100%";
        MemoryHigh = "768M";
        MemoryMax = "1G";
        TasksMax = 128;
      };
    };
  };
}
