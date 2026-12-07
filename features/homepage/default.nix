_: {
  den.aspects.homepage.nixos = {
    config,
    pkgs,
    ...
  }: let
    nextcloudUrl = "https://${(pkgs.lib.importJSON ../../infra/network/nextcloud.json).hostName}";
    woodpeckerUrl = "https://${(pkgs.lib.importJSON ../../infra/network/woodpecker.json).hostName}";
    headlampUrl = "https://${(pkgs.lib.importJSON ../../infra/network/headlamp.json).hostName}/";
    ctb = pkgs.lib.importJSON ../../infra/network/ctb.json;
    ctbUrl = "https://${ctb.hostName}";
    feedWidget = {
      type = "customapi";
      url = "http://127.0.0.1:3002/posts.json";
      refreshInterval = 30000;
    };
    health = mappings: {
      type = "customapi";
      url = "http://127.0.0.1:3001/status.json";
      refreshInterval = 30000;
      inherit mappings;
    };
    tls = name:
      health [
        {
          field = "certificates.${name}.status";
          label = "HTTPS";
        }
        {
          field = "certificates.${name}.days";
          label = "Dagen geldig";
        }
      ];
  in {
    imports = [./_monitor.nix ./_nitter.nix];
    services.homepage-dashboard = {
      enable = true;
      listenPort = 3000;
      allowedHosts = "home.example.invalid,localhost:3000,127.0.0.1:3000";
      customCSS = builtins.readFile ./custom.css;
      customJS = builtins.readFile ./rfc3339-clock.js + "\n" + builtins.readFile ./twitter-profile.js;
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
        layout = [
          {Infrastructuur = {};}
          {Diensten = {};}
          {Apps = {};}
          {Beheer = {};}
          {
            Updates = {
              style = "row";
              columns = 5;
            };
          }
          {CTB = {};}
        ];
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
              Headlamp = {
                icon = "/icons/k3s.svg";
                href = headlampUrl;
                description = "K3s · cluster, workloads en logs";
                siteMonitor = headlampUrl;
                widget = tls "k3s";
              };
            }
            {
              Proxmox = {
                icon = "/icons/proxmox.svg";
                href = "https://proxmox.example.invalid/";
                description = "POwerMonolith · virtuele machines en opslag";
                siteMonitor = "https://proxmox.example.invalid/";
                widgets = [
                  {
                    type = "proxmox";
                    url = "https://proxmox.example.invalid";
                    username = "{{HOMEPAGE_VAR_PROXMOX_USER}}";
                    password = "{{HOMEPAGE_VAR_PROXMOX_TOKEN}}";
                    node = "POwerMonolith";
                    fields = ["vms" "resources.cpu" "resources.mem"];
                  }
                  (tls "proxmox")
                ];
              };
            }
            {
              "Pi-hole" = {
                icon = "/icons/pi-hole.svg";
                href = "https://pihole.example.invalid/admin/";
                description = "DNS en netwerkfiltering";
                siteMonitor = "https://pihole.example.invalid/admin/";
                widgets = [
                  {
                    type = "pihole";
                    url = "https://pihole.example.invalid";
                    version = 6;
                    key = "{{HOMEPAGE_VAR_PIHOLE_KEY}}";
                    fields = ["queries" "blocked" "blocked_percent"];
                  }
                  (health [
                    {
                      field = "dns.status";
                      label = "DNS-query";
                    }
                    {
                      field = "certificates.pihole.status";
                      label = "HTTPS";
                    }
                    {
                      field = "certificates.pihole.days";
                      label = "Dagen geldig";
                    }
                  ])
                ];
              };
            }
            {
              FreeIPA = {
                icon = "/icons/freeipa.svg";
                href = "https://ldap.example.invalid/ipa/ui/";
                description = "Accounts, groepen en aanmeldingen";
                siteMonitor = "https://ldap.example.invalid/ipa/ui/";
                widgets = [
                  (health [
                    {
                      field = "ldap.status";
                      label = "LDAP-aanmeldingen";
                    }
                    {
                      field = "ldap.last";
                      label = "Laatste controle";
                      format = "relativeDate";
                      locale = "nl";
                    }
                  ])
                  (tls "freeipa")
                ];
              };
            }
          ];
        }
        {
          Diensten = [
            {
              Forgejo = {
                icon = "/icons/forgejo.svg";
                href = "https://forgejo.example.invalid/";
                description = "Git-repositories en samenwerking";
                siteMonitor = "https://forgejo.example.invalid/";
                widget = tls "forgejo";
              };
            }
            {
              Woodpecker = {
                icon = "${woodpeckerUrl}/favicons/favicon-light-default.svg";
                href = "${woodpeckerUrl}/";
                description = "CI-pipelines voor Forgejo";
              };
            }
            {
              Nextcloud = {
                icon = "${nextcloudUrl}/core/img/logo/logo.svg";
                href = "${nextcloudUrl}/";
                description = "Bestanden opslaan en delen";
                siteMonitor = "${nextcloudUrl}/status.php";
                widget = tls "nextcloud";
              };
            }
            {
              OpenBao = {
                icon = "/icons/openbao.svg";
                href = "https://openbao.example.invalid/";
                description = "Servicegeheimen en wachtwoordrotatie";
                siteMonitor = "https://openbao.example.invalid/v1/sys/health";
                widgets = [
                  (tls "openbao")
                  (health [
                    {
                      field = "rotation.status";
                      label = "Wachtwoordrotatie";
                    }
                    {
                      field = "rotation.last";
                      label = "Oudste rotatie";
                      format = "relativeDate";
                      locale = "nl";
                    }
                  ])
                ];
              };
            }
            {
              "Home Assistant" = {
                icon = "/icons/home-assistant.svg";
                href = "https://homeassistant.example.invalid/";
                description = "Slimme woning en automatisering";
                siteMonitor = "https://homeassistant.example.invalid/";
                widget = tls "homeassistant";
              };
            }
          ];
        }
        {
          Apps = [
            {
              "K3s POC" = {
                icon = "/icons/k3s.svg";
                href = "https://poc.apps.example.invalid/";
                description = "Testapp op K3s; de productieapp volgt later";
                siteMonitor = "https://poc.apps.example.invalid/healthz";
                widget = tls "k3s-poc";
              };
            }
            {
              "Huishoudboekje · POC" = {
                icon = "/icons/k3s.svg";
                href = "https://huishoudboekje.apps.example.invalid/";
                description = "Testapp op K3s; de productieapp volgt later";
                siteMonitor = "https://huishoudboekje.apps.example.invalid/healthz";
                widget = tls "huishoudboekje";
              };
            }
            {
              "Recepten · POC" = {
                icon = "/icons/k3s.svg";
                href = "https://recepten.apps.example.invalid/";
                description = "Testapp op K3s; de productieapp volgt later";
                siteMonitor = "https://recepten.apps.example.invalid/healthz";
                widget = tls "recepten";
              };
            }
          ];
        }
        {
          Beheer = [
            {
              "Kluisback-up" = {
                icon = "/icons/openbao.svg";
                href = "https://openbao.example.invalid/";
                description = "Versleutelde herstelkopie buiten Proxmox op Wodan";
                widget = health [
                  {
                    field = "backup.status";
                    label = "Back-up";
                  }
                  {
                    field = "backup.last";
                    label = "Laatste succes";
                    format = "relativeDate";
                    locale = "nl";
                  }
                  {
                    field = "credentials.status";
                    label = "Kluisverbinding";
                  }
                ];
              };
            }
            {
              Certificaten = {
                icon = "/icons/certificate.svg";
                href = "https://certs.example.invalid/";
                description = "Certificaatdownloads en Pi-hole HTTPS";
                siteMonitor = "https://certs.example.invalid/";
                widgets = [
                  (tls "certs")
                  (health [
                    {
                      field = "certificates.home.status";
                      label = "Homepage HTTPS";
                    }
                    {
                      field = "certificates.home.days";
                      label = "Homepage dagen";
                    }
                  ])
                  {
                    type = "customapi";
                    url = "https://certs.example.invalid/pihole-tls/status.json";
                    refreshInterval = 60000;
                    mappings = [
                      {
                        field = "status";
                        label = "Pi-hole vernieuwing";
                      }
                      {
                        field = "checked";
                        label = "Controle";
                        format = "relativeDate";
                        locale = "nl";
                      }
                    ];
                  }
                ];
              };
            }
          ];
        }
        {
          Updates = [
            {
              "Twitter / X · Tibo (@thsottiaux)" = {
                id = "twitter-updates";
                icon = "/icons/x.svg";
                href = "https://xitter.cf/thsottiaux/";
                description = "Banked of reset · feed lokaal ververst om de 15 minuten";
                widgets = [
                  (feedWidget
                    // {
                      mappings = [
                        {
                          field = "sourceStatus";
                          label = "Laatste feedcontrole";
                        }
                        {
                          field = "instance";
                          label = "RSS-bron";
                        }
                      ];
                    })
                  (feedWidget
                    // {
                      display = "dynamic-list";
                      mappings = {
                        items = "items";
                        name = "text";
                        label = "published";
                        limit = 5;
                        format = "relativeDate";
                        locale = "nl";
                        style = "short";
                        target = "{url}";
                      };
                    })
                ];
              };
            }
          ];
        }
        {
          CTB =
            [
              {
                Dashboard = {
                  icon = "/icons/k3s.svg";
                  href = "${ctbUrl}/";
                  description = "Candledashboard voor BTC-EUR en ADA-EUR";
                  siteMonitor = "${ctbUrl}/health/ready";
                  widget = tls "ctb";
                };
              }
            ]
            ++ pkgs.lib.optional (ctb.dagsterDashboardEnabled or false) {
              ${
                if ctb.dagsterOperatorEnabled or false
                then "Dagster"
                else "Dagster · alleen-lezen"
              } = {
                href = "${ctbUrl}/dagster/";
                description =
                  if ctb.dagsterOperatorEnabled or false
                  then "CTB-jobs starten, beheren en volgen"
                  else "Pipelines, uitvoeringen en logs";
              };
            };
        }
      ];
    };

    systemd.services.homepage-dashboard = {
      # Homepage caches its service list in the running process.
      restartTriggers = [config.environment.etc."homepage-dashboard/services.yaml".source];
      # Node must use the host's filtered public roots and internal CA certificates.
      environment = {
        HOSTNAME = "0.0.0.0";
        NODE_OPTIONS = "--use-openssl-ca";
        SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
        SSL_CERT_DIR = "${pkgs.emptyDirectory}";
      };
    };
    security.pki.certificateFiles = [../../hosts/physical/wodan/certs/proxmox.crt];
  };
}
