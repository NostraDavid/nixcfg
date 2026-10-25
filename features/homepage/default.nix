_: {
  den.aspects.homepage.nixos = {pkgs, ...}: {
    services.homepage-dashboard = {
      enable = true;
      listenPort = 3000;
      allowedHosts = "home.example.invalid,localhost:3000,127.0.0.1:3000";
      customJS = builtins.readFile ./rfc3339-clock.js;
      settings = {
        title = "example-net";
        description = "Diensten en beheer van example-net";
        language = "nl";
        theme = "dark";
        color = "slate";
        target = "_blank";
        headerStyle = "clean";
        statusStyle = "dot";
        disableUpdateCheck = true;
        quicklaunch = {
          searchDescriptions = true;
          hideInternetSearch = true;
        };
      };
      widgets = [
        {
          resources = {
            label = "Homepage";
            cpu = true;
            memory = true;
            uptime = true;
          };
        }
        {
          datetime = {
            locale = "sv-SE";
            text_size = "xl";
            format = {
              year = "numeric";
              month = "2-digit";
              day = "2-digit";
              hour = "2-digit";
              minute = "2-digit";
              second = "2-digit";
              hourCycle = "h23";
              timeZoneName = "longOffset";
              timeZone = "Europe/Amsterdam";
            };
          };
        }
      ];
      services = [
        {
          Infrastructuur = [
            {
              Proxmox = {
                icon = "proxmox.svg";
                href = "https://proxmox.example.invalid/";
                description = "POwerMonolith · virtuele machines en opslag";
                siteMonitor = "https://proxmox.example.invalid/";
              };
            }
            {
              "Pi-hole" = {
                icon = "pi-hole.svg";
                href = "https://pihole.example.invalid/admin/";
                description = "DNS en netwerkfiltering";
                siteMonitor = "https://pihole.example.invalid/admin/";
              };
            }
            {
              FreeIPA = {
                icon = "freeipa.svg";
                href = "https://ldap.example.invalid/ipa/ui/";
                description = "Accounts, groepen en aanmeldingen";
                siteMonitor = "https://ldap.example.invalid/ipa/ui/";
              };
            }
          ];
        }
        {
          Diensten = [
            {
              Forgejo = {
                icon = "forgejo.svg";
                href = "https://forgejo.example.invalid/";
                description = "Git-repositories en samenwerking";
                siteMonitor = "https://forgejo.example.invalid/";
              };
            }
            {
              OpenBao = {
                icon = "openbao.svg";
                href = "https://openbao.example.invalid/";
                description = "Servicegeheimen en wachtwoordrotatie";
                siteMonitor = "https://openbao.example.invalid/v1/sys/health";
              };
            }
            {
              "Home Assistant" = {
                icon = "home-assistant.svg";
                href = "https://homeassistant.example.invalid/";
                description = "Slimme woning en automatisering";
                siteMonitor = "https://homeassistant.example.invalid/";
              };
            }
          ];
        }
        {
          Beheer = [
            {
              Certificaten = {
                icon = "mdi-certificate-outline";
                href = "https://certs.example.invalid/";
                description = "Certificaatdownloads en Pi-hole HTTPS";
                siteMonitor = "https://certs.example.invalid/";
                widget = {
                  type = "customapi";
                  url = "https://certs.example.invalid/pihole-tls/status.json";
                  refreshInterval = 60000;
                  mappings = [
                    {
                      field = "status";
                      label = "Pi-hole HTTPS";
                    }
                    {
                      field = "days";
                      label = "Dagen geldig";
                    }
                    {
                      field = "checked";
                      label = "Controle";
                      format = "relativeDate";
                      locale = "nl";
                    }
                  ];
                };
              };
            }
          ];
        }
      ];
    };

    # Node must use the host's filtered public roots and internal CA certificates.
    systemd.services.homepage-dashboard.environment = {
      HOSTNAME = "0.0.0.0";
      NODE_OPTIONS = "--use-openssl-ca";
      SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
      SSL_CERT_DIR = "${pkgs.emptyDirectory}";
    };
    security.pki.certificateFiles = [../../hosts/physical/wodan/certs/proxmox.crt];
  };
}
