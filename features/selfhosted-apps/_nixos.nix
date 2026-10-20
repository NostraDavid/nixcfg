{stable, ...}: {
  users = {
    groups = {
      huishoudboekje = {};
      recepten = {};
    };
    users = {
      huishoudboekje = {
        isSystemUser = true;
        group = "huishoudboekje";
        home = "/srv/apps/huishoudboekje";
      };
      recepten = {
        isSystemUser = true;
        group = "recepten";
        home = "/srv/apps/recepten";
      };
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d /srv/apps 0755 root root -"
      "d /srv/apps/huishoudboekje 0750 huishoudboekje huishoudboekje -"
      "d /srv/apps/huishoudboekje/data 0750 huishoudboekje huishoudboekje -"
      "d /srv/apps/recepten 0750 recepten recepten -"
      "d /srv/apps/recepten/data 0750 recepten recepten -"
      "d /opt/huishoudboekje 0755 root root -"
      "d /opt/recepten 0755 root root -"
    ];

    services = {
      huishoudboekje = {
        description = "Huishoudboekje web application";
        after = [
          "network-online.target"
          "postgresql.service"
          "srv-apps.mount"
          "var-lib-postgresql.mount"
        ];
        requires = [
          "postgresql.service"
        ];
        wants = [
          "network-online.target"
        ];
        wantedBy = [
          "multi-user.target"
        ];
        unitConfig = {
          ConditionPathIsExecutable = "/opt/huishoudboekje/current/bin/huishoudboekje";
          ConditionPathIsMountPoint = "/srv/apps";
          RequiresMountsFor = [
            "/srv/apps"
            "/var/lib/postgresql"
          ];
        };
        environment = {
          HOST = "127.0.0.1";
          PORT = "3101";
          DATA_DIR = "/srv/apps/huishoudboekje/data";
          DATABASE_URL = "postgresql:///huishoudboekje?host=/run/postgresql";
        };
        serviceConfig = {
          User = "huishoudboekje";
          Group = "huishoudboekje";
          WorkingDirectory = "/srv/apps/huishoudboekje";
          ExecStart = "/opt/huishoudboekje/current/bin/huishoudboekje";
          Restart = "always";
          RestartSec = 5;
          UMask = "0077";
          NoNewPrivileges = true;
          PrivateDevices = true;
          PrivateTmp = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectSystem = "strict";
          ReadWritePaths = [
            "/srv/apps/huishoudboekje"
          ];
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
          RestrictNamespaces = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          CapabilityBoundingSet = "";
        };
      };

      recepten = {
        description = "Recepten en boodschappen web application";
        after = [
          "network-online.target"
          "postgresql.service"
          "srv-apps.mount"
          "var-lib-postgresql.mount"
        ];
        requires = [
          "postgresql.service"
        ];
        wants = [
          "network-online.target"
        ];
        wantedBy = [
          "multi-user.target"
        ];
        unitConfig = {
          ConditionPathIsExecutable = "/opt/recepten/current/bin/recepten";
          ConditionPathIsMountPoint = "/srv/apps";
          RequiresMountsFor = [
            "/srv/apps"
            "/var/lib/postgresql"
          ];
        };
        environment = {
          HOST = "127.0.0.1";
          PORT = "3102";
          DATA_DIR = "/srv/apps/recepten/data";
          DATABASE_URL = "postgresql:///recepten?host=/run/postgresql";
        };
        serviceConfig = {
          User = "recepten";
          Group = "recepten";
          WorkingDirectory = "/srv/apps/recepten";
          ExecStart = "/opt/recepten/current/bin/recepten";
          Restart = "always";
          RestartSec = 5;
          UMask = "0077";
          NoNewPrivileges = true;
          PrivateDevices = true;
          PrivateTmp = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectSystem = "strict";
          ReadWritePaths = [
            "/srv/apps/recepten"
          ];
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
          RestrictNamespaces = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          CapabilityBoundingSet = "";
        };
      };

      postgresql.unitConfig = {
        ConditionPathIsMountPoint = "/var/lib/postgresql";
        RequiresMountsFor = [
          "/var/lib/postgresql"
        ];
      };
    };
  };

  services.postgresql = {
    enable = true;
    package = stable.postgresql_16;
    ensureDatabases = [
      "huishoudboekje"
      "recepten"
    ];
    ensureUsers = [
      {
        name = "huishoudboekje";
        ensureDBOwnership = true;
      }
      {
        name = "recepten";
        ensureDBOwnership = true;
      }
    ];
  };

  services.nginx = {
    enable = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;
    recommendedProxySettings = true;
    virtualHosts = {
      "huishoudboekje.lab.invalid" = {
        locations."/" = {
          proxyPass = "http://127.0.0.1:3101";
          proxyWebsockets = true;
        };
      };
      "recepten.lab.invalid" = {
        locations."/" = {
          proxyPass = "http://127.0.0.1:3102";
          proxyWebsockets = true;
        };
      };
    };
  };
}
