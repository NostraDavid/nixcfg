{
  config,
  lib,
  pkgs,
  ...
}: let
  ctb = lib.importJSON ../../../infra/network/ctb.json;
  tcp = ctb.servingTcpEnabled;
  root = "/srv/ctb-data";
  dataDir = "${root}/postgresql-17-serving";
  live = "${root}/snapshots/${ctb.dashboardLiveExport}";
  mount = "srv-ctb\\x2ddata.mount";
  tls = "/etc/ctb/serving-tls";
  port = 5432;
  nodes = lib.unique config.services.ctb-data-vm.k3sNodeIPv4;
  nodeSet = "{ ${lib.concatStringsSep ", " nodes} }";
  postgres = config.services.postgresql.finalPackage;
  release = "/opt/ctb/releases/64af64e87779291f883deae254dda1f94a8a1d0d";
  ld = "/run/current-system/sw/share/nix-ld/lib";
  project = "/run/ctb-projection";
in {
  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_17;
    extensions = ps: [ps.timescaledb];
    inherit dataDir;
    initdbArgs = ["--data-checksums" "--encoding=UTF8"];
    ensureDatabases = ["ctb_serving"];
    ensureUsers = map (name: {
      inherit name;
      ensureClauses = {
        login = true;
        superuser = false;
        createdb = false;
        createrole = false;
        replication = false;
        bypassrls = false;
      };
    }) ["ctb_projection" "ctb_reader"];
    authentication = lib.mkForce (''
        local all         postgres       peer
        local ctb_serving ctb_projection peer
      ''
      + lib.optionalString tcp (lib.concatMapStrings (ip: ''
          hostssl ctb_serving ctb_reader ${ip}/32 cert
        '')
        nodes));
    settings =
      {
        inherit port;
        shared_preload_libraries = ["timescaledb"];
        "timescaledb.telemetry_level" = "off";
        "timescaledb.max_background_workers" = 4;
        shared_buffers = "256MB";
        work_mem = "8MB";
        maintenance_work_mem = "128MB";
        max_connections = 20;
        max_parallel_workers = 2;
        max_parallel_workers_per_gather = 1;
        max_wal_size = "2GB";
        unix_socket_directories = "/run/postgresql";
        listen_addresses = lib.mkForce (
          if tcp
          then ctb.dataAddress
          else ""
        );
      }
      // lib.optionalAttrs tcp {
        ssl = true;
        ssl_cert_file = "${tls}/server.crt";
        ssl_key_file = "${tls}/server.key";
        ssl_ca_file = "${tls}/client-ca.crt";
      };
  };

  users.groups.ctb_projection = {};
  users.users.ctb_projection = {
    isSystemUser = true;
    group = "ctb_projection";
  };

  # The existing NFS preparation verifies the UUID, filesystem, mount flags
  # and separation from /. Nothing on the publication path depends on SQL.
  systemd = {
    services = {
      ctb-serving-prepare = {
        description = "Prepare the PostgreSQL directory on the CTB data filesystem";
        bindsTo = [mount];
        requires = ["ctb-data-prepare.service"];
        after = [mount "ctb-data-prepare.service"];
        unitConfig.AssertPathIsMountPoint = root;
        serviceConfig.Type = "oneshot";
        path = [pkgs.coreutils pkgs.util-linux];
        script = ''
          if [[ "$(realpath -e ${root})" != ${root} || "$(stat -c %u ${root})" != 0 ]] \
            || (( 8#$(stat -c %a ${root}) & 022 )); then
            echo "${root} must be a root-owned mount path protected from group and other writes." >&2
            exit 1
          fi
          if [[ -L ${dataDir} ]] || mountpoint -q ${dataDir}; then
            echo "${dataDir} must be a directory on the CTB data filesystem." >&2
            exit 1
          fi
          if [[ ! -e ${dataDir} ]]; then
            install -d -o postgres -g postgres -m 0700 ${dataDir}
          fi
          if [[ ! -d ${dataDir} || "$(stat -c '%U:%G:%a' ${dataDir})" != postgres:postgres:700 ]]; then
            echo "${dataDir} must be owned by postgres:postgres with mode 0700." >&2
            exit 1
          fi
          shopt -s dotglob nullglob
          entries=(${dataDir}/*)
          if [[ ! -e ${dataDir}/PG_VERSION && ''${#entries[@]} -ne 0 ]]; then
            echo "${dataDir} is nonempty without PG_VERSION; refusing to initialize it." >&2
            exit 1
          fi
        '';
      };

      postgresql = {
        bindsTo = [mount] ++ lib.optional tcp "nftables.service";
        requires = ["ctb-serving-prepare.service"];
        after = [mount "ctb-serving-prepare.service"] ++ lib.optional tcp "nftables.service";
        unitConfig.AssertPathIsMountPoint = root;
      };

      ctb-serving-schema = {
        description = "Install or reconcile the CTB serving schema";
        wantedBy = ["multi-user.target"];
        requires = ["postgresql.service" "postgresql-setup.service"];
        after = ["postgresql.service" "postgresql-setup.service"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "postgres";
          Group = "postgres";
          ExecStart = "${postgres}/bin/psql -X --no-password --host=/run/postgresql --dbname=ctb_serving --set=ON_ERROR_STOP=1 --file=${./serving.sql}";
          PrivateNetwork = true;
          RestrictAddressFamilies = ["AF_UNIX"];
          ProtectSystem = "strict";
          ProtectHome = true;
          NoNewPrivileges = true;
        };
      };

      ctb-projection = {
        description = "Project the published public candles into CTB serving";
        bindsTo = [mount];
        requires = ["ctb-serving-schema.service"];
        after = [mount "ctb-serving-schema.service" "ctb-snapshot-publish.service"];
        unitConfig = {
          AssertPathIsMountPoint = root;
          ConditionPathExists = "${live}/publication.json";
        };
        path = [postgres];
        environment = {
          NIX_LD = "${ld}/ld.so";
          NIX_LD_LIBRARY_PATH = ld;
          LD_LIBRARY_PATH = ld;
          OTEL_SDK_DISABLED = "true";
          PGHOST = "/run/postgresql";
        };
        serviceConfig = {
          Type = "oneshot";
          User = "ctb_projection";
          Group = "ctb_projection";
          RuntimeDirectory = "ctb-projection";
          RuntimeDirectoryMode = "0700";
          ExecStart = "${release}/dagster-runtime/.venv/bin/python -IB ${./project.py} --project-root ${project} --publication ${live}/publication.json";
          TimeoutStartSec = "10min";
          UMask = "0077";
          BindReadOnlyPaths = [
            "${live}/curated:${project}/var/data/curated"
            "${live}/odcs:${project}/var/contracts/odcs"
          ];
          InaccessiblePaths = ["-${root}/producer" "${root}/incoming" dataDir "-${tls}"];
          PrivateNetwork = true;
          RestrictAddressFamilies = ["AF_UNIX"];
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          NoNewPrivileges = true;
        };
      };
    };
    timers.ctb-projection = {
      description = "Project public CTB candles after the publication window";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "*-*-* *:0/2:45";
        AccuracySec = "5s";
        Persistent = true;
      };
    };
  };

  networking.firewall.extraInputRules = lib.mkIf tcp ''
    ip saddr ${nodeSet} ip daddr ${ctb.dataAddress} tcp dport ${toString port} accept
  '';
  networking.nftables.tables.ctb-serving = lib.mkIf tcp {
    family = "inet";
    content = ''
      chain input {
        type filter hook input priority filter - 1; policy accept;
        ip saddr ${nodeSet} ip daddr ${ctb.dataAddress} tcp dport ${toString port} return
        tcp dport ${toString port} drop
      }
    '';
  };
}
