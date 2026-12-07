{
  config,
  lib,
  pkgs,
  hostname,
  main-user,
  ...
}: let
  ctb = lib.importJSON ../../../infra/network/ctb.json;
  address = ctb.identityAddress;
  management = "192.168.2.102";
  proxy = "192.168.2.111";
  publicName = ctb.identityHostName;
  state = "/srv/ctb-identity";
  stateDevice = "/dev/disk/by-uuid/${ctb.identityVolumeUuid}";
  postgresData = "${state}/postgresql/17";
  caddyData = "${state}/caddy";
  backendCa = "${caddyData}/.local/share/caddy/pki/authorities/local";
  mountUnit = "srv-ctb\\x2didentity.mount";
  mounted = {
    requires = [mountUnit "ctb-identity-prepare.service"];
    after = [mountUnit "ctb-identity-prepare.service"];
    unitConfig.AssertPathIsMountPoint = state;
  };
  realm = lib.importJSON ./ctb-realm.json;
  ldap = lib.importJSON ./freeipa-ctb.json;
  federatedRealm =
    realm
    // {
      components.${ldap.providerType} = [(builtins.removeAttrs ldap ["providerType"])];
    };
  realmFile = assert realm.realm
  == "ctb"
  && realm.sslRequired == "all"
  && !realm.registrationAllowed
  && (realm.users or []) == []
  && (realm.identityProviders or []) == []
  && ldap.config.editMode == ["READ_ONLY"]
  && ldap.config.importEnabled == ["false"]
  && noCredentials federatedRealm;
    pkgs.writeText "ctb-realm.json" (builtins.toJSON federatedRealm);
  noCredentials = value:
    if builtins.isAttrs value
    then
      lib.all (name:
        !(builtins.elem name ["secret" "clientSecret" "credentials" "password" "privateKey"])
        && noCredentials value.${name}) (builtins.attrNames value)
    else if builtins.isList value
    then lib.all noCredentials value
    else true;
in {
  assertions = [
    {
      assertion =
        builtins.match "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}" ctb.identityVolumeUuid
        != null
        && ctb.identityVolumeUuid != "00000000-0000-0000-0000-000000000000";
      message = "Set the exact lowercase UUID of the existing CTB identity state disk.";
    }
  ];

  system.stateVersion = "26.05";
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
  fileSystems.${state} = {
    device = stateDevice;
    fsType = "ext4";
    options = ["nofail" "x-systemd.device-timeout=30s" "nodev" "nosuid" "noexec"];
  };
  networking = {
    hostName = hostname;
    useDHCP = false;
    interfaces.ens18.ipv4.addresses = [
      {
        inherit address;
        prefixLength = 24;
      }
    ];
    defaultGateway = {
      address = "192.168.2.1";
      interface = "ens18";
    };
    nameservers = [management];
    nftables.enable = true;
    firewall.extraInputRules = ''
      iifname "ens18" ip saddr ${management} tcp dport 22 accept
      iifname "ens18" ip saddr ${proxy} tcp dport ${toString ctb.identityBackendPort} accept
    '';
  };

  users = {
    groups.keycloak = {};
    users = {
      ${main-user} = {
        isNormalUser = true;
        extraGroups = ["wheel"];
        openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDpqILWYPLnnke+4O3dAj61p8p+RghxZhTuP32TP6l07 david@nixos"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJaTWrJGOvCf4dpAechU1ak3L+cylIrQtnjZsyMk/nSk david@nixos"
        ];
      };
      keycloak = {
        isSystemUser = true;
        group = "keycloak";
      };
    };
  };
  security.sudo.wheelNeedsPassword = false;

  services = {
    qemuGuest.enable = true;
    openssh = {
      enable = true;
      openFirewall = false;
      listenAddresses = [
        {
          addr = address;
          port = 22;
        }
      ];
      settings = {
        AllowUsers = [main-user];
        AuthenticationMethods = "publickey";
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        AllowAgentForwarding = false;
        AllowTcpForwarding = "no";
        X11Forwarding = false;
      };
    };
    postgresql = {
      enable = true;
      package = pkgs.postgresql_17;
      dataDir = postgresData;
      ensureDatabases = ["keycloak"];
      ensureUsers = [
        {
          name = "keycloak";
          ensureDBOwnership = true;
        }
      ];
      authentication = lib.mkForce ''
        local all postgres peer
        local keycloak keycloak peer
      '';
      settings = {
        listen_addresses = lib.mkForce "";
        unix_socket_directories = lib.mkForce "/run/postgresql";
        max_connections = 24;
        shared_buffers = "128MB";
        work_mem = "4MB";
        maintenance_work_mem = "64MB";
      };
    };

    keycloak = {
      enable = true;
      database = {
        host = "/run/postgresql";
        createLocally = false;
      };
      plugins = with pkgs.keycloak.plugins; [junixsocket-common junixsocket-native-common];
      # Enable --import-realm; the startup script installs the generated seed.
      realmFiles = [./ctb-realm.json];
      settings = {
        hostname = "https://${publicName}";
        truststore-paths = "${../../../certs/freeipa.crt}";
        hostname-strict = true;
        hostname-backchannel-dynamic = false;
        http-relative-path = "/";
        http-host = "127.0.0.1";
        http-port = 8080;
        http-enabled = true;
        proxy-headers = "xforwarded";
        proxy-trusted-addresses = "127.0.0.1/32";
        cache = "local";
        db-pool-initial-size = 2;
        db-pool-min-size = 2;
        db-pool-max-size = 12;
        http-max-queued-requests = 32;
      };
    };

    caddy = {
      enable = true;
      enableReload = false;
      dataDir = caddyData;
      globalConfig = ''
        admin off
        skip_install_trust
        auto_https disable_redirects
        servers {
          protocols h1 h2
          trusted_proxies static ${proxy}/32
          trusted_proxies_strict
        }
      '';
      virtualHosts."https://${ctb.identityBackendHostName}:${toString ctb.identityBackendPort}" = {
        logFormat = lib.mkForce null;
        extraConfig = ''
          bind ${address}
          tls internal
          @edge remote_ip ${proxy}/32
          handle @edge {
            reverse_proxy 127.0.0.1:8080 {
              header_up Host ${publicName}
              header_up X-Forwarded-Host ${publicName}
              header_up X-Forwarded-Proto https
              header_up X-Forwarded-Port 443
              header_up X-Forwarded-For {client_ip}
              header_up -Forwarded
              header_up -X-Forwarded-Prefix
            }
          }
          handle {
            respond 403
          }
        '';
      };
    };
  };

  # Stage the seed inside RuntimeDirectory on every start, including restarts.
  systemd.tmpfiles.settings."10-keycloak" = lib.mkForce {};
  systemd.services = {
    ctb-identity-prepare = {
      requires = [mountUnit];
      after = [mountUnit];
      unitConfig.AssertPathIsMountPoint = state;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      path = [pkgs.coreutils pkgs.util-linux];
      script = ''
        set -eu
        state_device="$(findmnt -rn -M ${state} -S ${stateDevice} -t ext4 -O nodev,nosuid,noexec -o MAJ:MIN)"
        root_device="$(findmnt -rn -M / -o MAJ:MIN)"
        test -n "$state_device"
        test -n "$root_device"
        test "$state_device" != "$root_device"
        install -d -m 0700 -o postgres -g postgres ${state}/postgresql ${postgresData}
        install -d -m 0700 -o caddy -g caddy ${caddyData}
      '';
    };
    postgresql = lib.mkMerge [
      mounted
      {
        # Stop before the NixOS module's initdb branch if existing storage is missing.
        preStart = lib.mkBefore ''
          if [ ! -f ${postgresData}/PG_VERSION ] || [ "$(<${postgresData}/PG_VERSION)" != 17 ]; then
            echo 'Expected an existing PostgreSQL 17 data directory on the CTB identity volume.' >&2
            exit 1
          fi
        '';
        serviceConfig = {
          MemoryHigh = "512M";
          MemoryMax = "768M";
        };
      }
    ];
    keycloak = {
      requires = ["postgresql.target"];
      after = ["postgresql.target"];
      environment.JAVA_OPTS_KC_HEAP = "-Xms256m -Xmx768m";
      path = [config.services.postgresql.package pkgs.coreutils];
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        AmbientCapabilities = lib.mkForce "";
        EnvironmentFile = "-/run/ctb-identity-bootstrap/admin.env";
        MemoryHigh = "1280M";
        MemoryMax = "1536M";
        Restart = "on-failure";
        RestartPreventExitStatus = 78;
        RestartSec = "5s";
      };
      script = lib.mkBefore ''
        set -eu
        schema_ready="$(psql -XAtq -v ON_ERROR_STOP=1 -h /run/postgresql -U keycloak -d keycloak \
          -c "SELECT to_regclass('public.realm') IS NOT NULL")"
        if [ "$schema_ready" = f ]; then
          if [ -z "''${KC_BOOTSTRAP_ADMIN_USERNAME:-}" ] || [ -z "''${KC_BOOTSTRAP_ADMIN_PASSWORD:-}" ]; then
            echo 'Fresh Keycloak database requires the transient bootstrap admin environment file.' >&2
            exit 78
          fi
        fi
        install -d -m 0700 /run/keycloak/data/import
        install -m 0600 ${realmFile} /run/keycloak/data/import/ctb-realm.json
      '';
    };
    caddy = lib.mkMerge [
      mounted
      {
        wants = ["network-online.target"];
        after = ["network-online.target"];
        # The edge already pins this root; a missing root requires restoring Caddy state.
        unitConfig.AssertPathExists = ["${backendCa}/root.crt" "${backendCa}/root.key"];
        serviceConfig = {
          MemoryHigh = "96M";
          MemoryMax = "192M";
        };
      }
    ];
  };
}
