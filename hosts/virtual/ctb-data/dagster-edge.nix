{
  config,
  lib,
  ...
}: let
  ctb = lib.importJSON ../../../infra/network/ctb.json;
  edge = "192.168.2.111";
  backend = "ctb-dagster-backend.powerlan.empire";
  port = 8444;
  listener = toString port;
  operator = ctb.dagsterOperatorEnabled or false;
  caddyUid = config.users.users.${config.services.caddy.user}.uid;
in {
  config = lib.mkIf (ctb.dagsterDashboardEnabled or false) {
    services.caddy = {
      enable = true;
      openFirewall = false;
      globalConfig = ''
        skip_install_trust
        auto_https disable_redirects
        servers {
          protocols h1 h2
        }
      '';
      virtualHosts."https://${backend}:${listener}" = {
        logFormat = lib.mkForce null;
        extraConfig = ''
          bind ${ctb.dataAddress}
          tls internal
          @edge {
            remote_ip ${edge}/32
            path /dagster /dagster/*
          }
          handle @edge {
            reverse_proxy 127.0.0.1:3000 {
              header_up Host ${ctb.hostName}
              header_up -Cookie
              header_up -Authorization
            }
          }
          handle {
            respond 403
          }
        '';
      };
    };

    systemd.services.caddy = {
      bindsTo = ["nftables.service"];
      requires = ["ctb-dagster-view.service"];
      after = ["nftables.service" "ctb-dagster-view.service"];
      unitConfig.ConditionPathExists = "/etc/ctb/dagster-view/ready";
    };

    networking = {
      firewall.extraInputRules = ''
        ip saddr ${edge} ip daddr ${ctb.dataAddress} tcp dport ${listener} accept
      '';
      nftables.tables.ctb-dagster = {
        family = "inet";
        content =
          ''
            chain input {
              type filter hook input priority filter - 1; policy accept;
              ip saddr ${edge} ip daddr ${ctb.dataAddress} tcp dport ${listener} return
              tcp dport ${listener} drop
              udp dport ${listener} drop
            }
          ''
          + lib.optionalString operator ''
            chain output {
              type filter hook output priority filter - 1; policy accept;
              ip daddr 127.0.0.1 tcp dport 3000 meta skuid { 0, ${toString caddyUid} } return
              ip daddr 127.0.0.1 tcp dport 3000 reject with tcp reset
            }
          '';
      };
    };
  };
}
