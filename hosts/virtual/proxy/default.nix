{
  den,
  constructors,
  ...
}: {
  den.hosts.x86_64-linux.proxy = {
    aspect = den.aspects.host-proxy;
    instantiate = constructors.nixos {
      hostname = "proxy";
    };
  };

  den.aspects.host-proxy = {
    includes = with den.aspects; [
      proxmox-guest
    ];
    nixos = {
      lib,
      main-user,
      pkgs,
      ...
    }: let
      nextcloud = lib.importJSON ../../../infra/network/nextcloud.json;
      ci = lib.importJSON ../../../infra/network/woodpecker.json;
      headlamp = lib.importJSON ../../../infra/network/headlamp.json;
      ctb = lib.importJSON ../../../infra/network/ctb.json;
      initializeDisk = pkgs.writeShellApplication {
        name = "proxy-initialize-disk";
        runtimeInputs = [
          pkgs.util-linux
          pkgs.e2fsprogs
          pkgs.diffutils
          pkgs.coreutils
        ];
        text = builtins.readFile ../../../scripts/lab-initialize-disk.sh;
      };
      backendCaCert = "/srv/proxy/backend-root.crt";
      acmeTls = ''
        tls {
          issuer acme {
            dir https://192.168.2.113:8443/acme/local/directory
            trusted_roots ${../../../certs/forgejo-ca.crt}
          }
        }
      '';
      certificateSiteConfig = ''
        reverse_proxy https://192.168.2.113 {
          transport http {
            tls_trust_pool file ${../../../certs/forgejo-ca.crt}
          }
        }
      '';
      dagsterOperator = ctb.dagsterOperatorEnabled or false;
      dagsterPrecheck =
        if dagsterOperator
        then "/internal/dagster-access"
        else "/api/v1/config";
      dagsterConfig = assert (!dagsterOperator || ((ctb.dagsterDashboardEnabled or false) && builtins.isString (ctb.dagsterOperatorSubject or null)));
        lib.optionalString (ctb.dagsterDashboardEnabled or false) ''
          @dagster path /dagster /dagster/*
          handle @dagster {
            # Deferred filtering also covers WebSocket upgrade responses.
            header {
              defer
              Cache-Control "private, no-store"
              -CDN-Cache-Control
              -Surrogate-Control
              -Expires
              -Set-Cookie
              -Clear-Site-Data
              Referrer-Policy no-referrer
              X-Frame-Options DENY
              +Content-Security-Policy "frame-ancestors 'none'"
            }
            ${lib.optionalString dagsterOperator ''
            @unexpectedMethod not method GET HEAD POST
            respond @unexpectedMethod 405
            @foreignPost {
              method POST
              not header Origin https://${ctb.hostName}
            }
            respond @foreignPost 403
            @foreignUpgrade {
              header Upgrade *
              not header Origin https://${ctb.hostName}
            }
            respond @foreignUpgrade 403
          ''}
            reverse_proxy 192.168.2.106:8080 {
              # Rewrite only the precheck; the original request is used after a 2xx.
              method GET
              rewrite ${dagsterPrecheck}?
              header_up Host ${ctb.hostName}
              header_up -Authorization
              header_up -Connection
              header_up -Upgrade
              header_up -Forwarded
              transport http {
                response_header_timeout 5s
              }
              @authenticated status ${
            if dagsterOperator
            then "204"
            else "2xx"
          }
              handle_response @authenticated {
                reverse_proxy https://${ctb.dataAddress}:8444 {
                  header_up Host ctb-dagster-backend.powerlan.empire
                  header_up -Cookie
                  header_up -Authorization
                  header_up -Forwarded
                  stream_timeout 5m
                  transport http {
                    tls_server_name ctb-dagster-backend.powerlan.empire
                    tls_trust_pool file /srv/proxy/ctb-dagster-backend-root.crt
                  }
                }
              }
              @unauthenticated status 401
              handle_response @unauthenticated {
                @navigation {
                  method GET
                  header Sec-Fetch-Mode navigate
                  header Sec-Fetch-Dest document
                  not header Upgrade *
                }
                handle @navigation {
                  reverse_proxy 192.168.2.106:8080 {
                    method GET
                    rewrite /internal/dagster-login-redirect?
                    header_up Host ${ctb.hostName}
                    header_up X-CTB-Return-To {http.request.orig_uri}
                    header_up -Cookie
                    header_up -Authorization
                    header_up -Forwarded
                    transport http {
                      response_header_timeout 5s
                    }
                  }
                }
                header Content-Type "text/html; charset=utf-8"
                respond `<a href="/login">Aanmelden bij CTB</a>` 401
              }
              ${lib.optionalString dagsterOperator ''
            @deniedOperator status 403
            handle_response @deniedOperator {
              respond "Dagster vereist CTB-operatorrechten." 403
            }
          ''}
              handle_response {
                respond 502
              }
            }
          }
        '';
    in {
      environment.systemPackages = [pkgs.openssl];
      networking = {
        hostName = "proxy";
        useDHCP = false;
        interfaces.ens18.ipv4.addresses = [
          {
            address = "192.168.2.111";
            prefixLength = 24;
          }
        ];
        defaultGateway = "192.168.2.1";
        nameservers = [
          "192.168.2.102"
        ];
        firewall.allowedTCPPorts = [
          2222
        ];
      };
      fileSystems = {
        "/" = {
          device = "/dev/disk/by-label/nixos";
          fsType = "ext4";
        };
        "/srv/proxy" = {
          device = "/dev/disk/by-label/proxy-state";
          fsType = "ext4";
          options = [
            "nofail"
            "x-systemd.device-timeout=11min"
          ];
        };
      };
      boot = {
        loader.grub.device = lib.mkForce "/dev/vda";
        initrd.availableKernelModules = [
          "virtio_blk"
        ];
        kernelParams = [
          "console=ttyS0"
        ];
      };
      services = {
        qemuGuest.enable = true;
        caddy = {
          enable = true;
          dataDir = "/srv/proxy/caddy-acme";
          globalConfig = "skip_install_trust";
          virtualHosts = {
            "http://192.168.2.111".extraConfig = certificateSiteConfig;
            "https://192.168.2.111".extraConfig = acmeTls + certificateSiteConfig;
            "poc.apps.powerlan.empire".extraConfig =
              acmeTls
              + ''
                reverse_proxy 192.168.2.106:8080
              '';
            ${ctb.hostName} = {
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                # Only the 401 navigation handler can call the login bridge with a return URI.
                request_header -X-CTB-Return-To
                respond /internal/dagster-login-redirect 404
                ${dagsterConfig}reverse_proxy 192.168.2.106:8080
              '';
            };
            ${ctb.previewHostName} = {
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                reverse_proxy 192.168.2.106:8080
              '';
            };
            ${ctb.identityHostName} = {
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                @registration path /realms/ctb/login-actions/registration /realms/ctb/login-actions/registration/*
                @ctbLogin path /realms/ctb/.well-known/openid-configuration /realms/ctb/protocol/openid-connect/auth /realms/ctb/protocol/openid-connect/token /realms/ctb/protocol/openid-connect/certs /realms/ctb/protocol/openid-connect/logout /realms/ctb/login-actions/* /resources/*
                route {
                  respond @registration 404
                  reverse_proxy @ctbLogin https://${ctb.identityAddress}:${toString ctb.identityBackendPort} {
                    header_up Host ${ctb.identityBackendHostName}
                    header_up X-Forwarded-Host ${ctb.identityHostName}
                    header_up X-Forwarded-Proto https
                    header_up X-Forwarded-Port 443
                    header_up -Forwarded
                    header_up -X-Forwarded-Prefix
                    transport http {
                      tls_server_name ${ctb.identityBackendHostName}
                      tls_trust_pool file /srv/proxy/keycloak-backend-root.crt
                    }
                  }
                  respond 404
                }
              '';
            };
            "huishoudboekje.apps.powerlan.empire".extraConfig =
              acmeTls
              + ''
                reverse_proxy 192.168.2.106:8080
              '';
            "recepten.apps.powerlan.empire".extraConfig =
              acmeTls
              + ''
                reverse_proxy 192.168.2.106:8080
              '';
            "recepten.powerlan.empire" = {
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                # The UI ignores forwarded headers and grants guest access based on the peer IP.
                @outsideHome not remote_ip 192.168.2.0/24
                respond @outsideHome 403
                reverse_proxy 192.168.2.107:42011 {
                  header_down Set-Cookie "^(.+)$" "$1; Secure"
                }
              '';
            };
            # Stop Caddy's automatic HTTP-to-HTTPS fallback for the retired host.
            "http://${headlamp.legacyHostName}" = {
              logFormat = lib.mkForce null;
              extraConfig = "abort";
            };
            ${headlamp.hostName} = {
              # OIDC callbacks contain short-lived authorization codes.
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                header Referrer-Policy no-referrer
                @oidcDenied {
                  path /oidc-callback
                  query errors=*
                }
                handle @oidcDenied {
                  header Content-Type "text/html; charset=utf-8"
                  header Cache-Control no-store
                  respond <<HTML
                  <!doctype html>
                  <html lang="nl">
                  <meta charset="utf-8">
                  <meta name="viewport" content="width=device-width, initial-scale=1">
                  <title>Headlamp: aanmelding geweigerd</title>
                  <main>
                    <h1>Aanmelden bij Headlamp is niet gelukt</h1>
                    <p>Gebruik LDAP met je FreeIPA-beheeraccount dat eindigt op -adm en lid is van grp-infra-admin.</p>
                    <p>OpenBao onthoudt je vorige account. Meld daar eerst af als het verkeerde account wordt gebruikt.</p>
                    <ol>
                      <li><a href="https://openbao.powerlan.empire/ui/vault/logout" target="_blank" rel="noopener noreferrer">Afmelden bij OpenBao</a>, keer daarna terug naar dit venster.</li>
                      <li><a href="/oidc?cluster=main">Een nieuwe aanmelding starten</a>.</li>
                    </ol>
                  </main>
                  </html>
                  HTML 403
                }
                handle {
                  reverse_proxy 192.168.2.106:8080
                }
              '';
            };
            "home.powerlan.empire".extraConfig =
              acmeTls
              + ''
                handle_path /icons/* {
                  root * ${../../../features/homepage/icons}
                  file_server
                }
                handle {
                  reverse_proxy 192.168.2.103:3000
                }
              '';
            "proxmox.powerlan.empire" = {
              # Console URLs contain short-lived authentication tickets.
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                @ciAgent remote_ip ${ci.address}
                respond @ciAgent 403
                reverse_proxy https://192.168.2.100:8006 {
                  header_up Host {host}
                  flush_interval -1
                  stream_close_delay 5m
                  transport http {
                    tls_server_name 192.168.2.100
                    tls_trust_pool file ${./proxmox-ca.crt}
                  }
                }
              '';
            };
            "homeassistant.powerlan.empire" = {
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                reverse_proxy 192.168.2.109:8123
              '';
            };
            "forgejo.powerlan.empire".extraConfig = ''
              ${acmeTls}
              reverse_proxy https://192.168.2.110:8443 {
                header_up Host forgejo-backend.powerlan.empire
                transport http {
                  tls_server_name forgejo-backend.powerlan.empire
                  tls_trust_pool file ${backendCaCert}
                }
              }
            '';
            ${nextcloud.hostName} = {
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                reverse_proxy https://${nextcloud.address}:${toString nextcloud.backendPort} {
                  header_up Host ${nextcloud.backendHostName}
                  transport http {
                    tls_server_name ${nextcloud.backendHostName}
                    tls_trust_pool file /srv/proxy/nextcloud-backend-root.crt
                  }
                }
              '';
            };
            ${ci.hostName} = {
              logFormat = lib.mkForce null;
              extraConfig = ''
                ${acmeTls}
                reverse_proxy https://${ci.address}:${toString ci.backendPort} {
                  header_up Host ${ci.backendHostName}
                  transport http {
                    tls_server_name ${ci.backendHostName}
                    tls_trust_pool file /srv/proxy/woodpecker-backend-root.crt
                  }
                }
              '';
            };
            "forgejo.home.arpa".extraConfig = ''
              ${acmeTls}
              redir https://forgejo.powerlan.empire{uri} permanent
            '';
          };
        };
      };

      systemd.services = {
        proxy-data-init = {
          description = "Initialize only the designated, zero-filled proxy data disk";
          requiredBy = [
            "srv-proxy.mount"
          ];
          before = [
            "srv-proxy.mount"
          ];
          after = [
            "systemd-udev-trigger.service"
          ];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "10min";
          };
          path = [
            pkgs.coreutils
          ];
          script = ''
            for attempt in $(seq 1 15); do
              if [ -b /dev/disk/by-id/virtio-proxy-state ]; then
                exec ${initializeDisk}/bin/proxy-initialize-disk /dev/disk/by-id/virtio-proxy-state proxy-state
              fi
              sleep 1
            done
            echo 'Missing proxy data disk: /dev/disk/by-id/virtio-proxy-state' >&2
            exit 1
          '';
        };
        proxy-data-directories = {
          description = "Create Caddy directory only on the mounted proxy data disk";
          requiredBy = [
            "caddy.service"
          ];
          before = [
            "caddy.service"
          ];
          requires = [
            "srv-proxy.mount"
          ];
          after = [
            "srv-proxy.mount"
          ];
          unitConfig.AssertPathIsMountPoint = "/srv/proxy";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          path = [
            pkgs.coreutils
          ];
          script = ''
            install -d -m 0700 -o caddy -g caddy /srv/proxy/caddy-acme
            # Keep unrelated proxy sites bootable before the CI backend CA is installed.
            if [ ! -e /srv/proxy/woodpecker-backend-root.crt ]; then
              install -m 0644 ${../../../certs/forgejo-ca.crt} /srv/proxy/woodpecker-backend-root.crt
            fi
          '';
        };
        caddy = {
          requires = [
            "proxy-data-directories.service"
            "srv-proxy.mount"
          ];
          after = [
            "proxy-data-directories.service"
            "srv-proxy.mount"
          ];
          unitConfig.AssertPathIsMountPoint = "/srv/proxy";
        };
        forgejo-ssh = {
          description = "Forward Forgejo SSH to VM 110";
          serviceConfig = {
            ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 192.168.2.110:2222";
            DynamicUser = true;
          };
        };
      };
      systemd.sockets.forgejo-ssh = {
        description = "Forgejo SSH entry point";
        wantedBy = [
          "sockets.target"
        ];
        listenStreams = [
          "2222"
        ];
      };

      users.users.${main-user} = {
        isNormalUser = true;
        extraGroups = [
          "wheel"
        ];
        openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDpqILWYPLnnke+4O3dAj61p8p+RghxZhTuP32TP6l07 david@nixos"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJaTWrJGOvCf4dpAechU1ak3L+cylIrQtnjZsyMk/nSk david@nixos"
        ];
      };
      security.sudo.wheelNeedsPassword = false;
      system.stateVersion = "26.05";
    };
  };
}
