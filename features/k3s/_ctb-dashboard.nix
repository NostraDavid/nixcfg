{
  config,
  lib,
  pkgs,
  ...
}: let
  ctb = lib.importJSON ../../infra/network/ctb.json;
  dagsterOperatorSubject = ctb.dagsterOperatorSubject or null;
  namespace = "ctb";
  dashboard = "ctb-dashboard";
  dashboardMetadata = {
    name = dashboard;
    inherit namespace;
  };
  dashboardLabels."app.kubernetes.io/name" = dashboard;
  dashboardConfigMap = "ctb-dashboard-fmg5b64dkg";
  oidcCaConfigMap = "ctb-oidc-ca-c6h5cgbm5m";
  sql = ctb.dashboardSqlEnabled;
  sqlMount = "/etc/ctb/serving";
  archive = "/var/lib/rancher/k3s/ctb-releases/${ctb.dashboardArchiveSha256}.oci.tar";
  imageRepository = lib.head (lib.splitString "@" ctb.dashboardImage);
  imageDigest = lib.last (lib.splitString "@" ctb.dashboardImage);
  volumeName = export: "ctb-curated-${lib.toLower export}";
  curatedVolume = volumeName ctb.dashboardLiveExport;
  volumes = export: let
    name = volumeName export;
  in [
    {
      apiVersion = "v1";
      kind = "PersistentVolume";
      metadata.name = name;
      spec = {
        accessModes = ["ReadOnlyMany"];
        capacity.storage = "10Gi";
        claimRef = {inherit namespace name;};
        mountOptions =
          ["nfsvers=4.2" "proto=tcp" "hard" "ro" "nodev" "nosuid" "noexec"]
          ++ lib.optionals (export == ctb.dashboardLiveExport) ["lookupcache=none" "actimeo=5"];
        nfs = {
          path = "/${export}";
          readOnly = true;
          server = ctb.dataAddress;
        };
        persistentVolumeReclaimPolicy = "Retain";
        storageClassName = "";
        volumeMode = "Filesystem";
      };
    }
    {
      apiVersion = "v1";
      kind = "PersistentVolumeClaim";
      metadata = {inherit namespace name;};
      spec = {
        accessModes = ["ReadOnlyMany"];
        resources.requests.storage = "10Gi";
        storageClassName = "";
        volumeMode = "Filesystem";
        volumeName = name;
      };
    }
  ];
  healthCheck = path: {
    inherit path;
    port = "http";
    httpHeaders = [
      {
        name = "Host";
        value = "localhost";
      }
    ];
  };
in {
  systemd.services.ctb-dashboard-image = {
    description = "Ensure the pinned CTB Dashboard image is present in K3s";
    wantedBy = ["multi-user.target"];
    requires = ["k3s.service"];
    after = ["k3s.service"];
    unitConfig.AssertPathIsMountPoint = "/var/lib/rancher/k3s";
    path = [config.services.k3s.package pkgs.coreutils pkgs.gawk];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "120s";
    };
    script = ''
      set -euo pipefail
      has_image() {
        k3s ctr images ls | awk -v ref='${ctb.dashboardImage}' -v digest='${imageDigest}' \
          '$1 == ref && $3 == digest { found = 1 } END { exit !found }'
      }
      if has_image; then
        exit 0
      fi
      test -f ${archive}
      test ! -L ${archive}
      printf '%s  %s\n' '${ctb.dashboardArchiveSha256}' '${archive}' | sha256sum -c -
      k3s ctr images import --digests ${archive}
      if ! has_image; then
        # Some OCI archives import the manifest under the release tag only.
        source=$(k3s ctr images ls | awk -v repo='${imageRepository}:' -v digest='${imageDigest}' \
          'index($1, repo) == 1 && $3 == digest && !found { print $1; found = 1 }')
        test -n "$source"
        k3s ctr images tag "$source" '${ctb.dashboardImage}'
      fi
      has_image
    '';
  };

  services.k3s.manifests.ctb-dashboard.content =
    [
      {
        apiVersion = "v1";
        kind = "Namespace";
        metadata = {
          name = namespace;
          labels = {
            "pod-security.kubernetes.io/enforce" = "restricted";
            "pod-security.kubernetes.io/enforce-version" = "v1.36";
          };
        };
      }
      {
        apiVersion = "v1";
        kind = "ConfigMap";
        metadata = {
          name = dashboardConfigMap;
          inherit namespace;
        };
        data = {
          CTB_DASHBOARD_ORIGIN = "https://${ctb.hostName}";
          CTB_OIDC_ISSUER = "https://${ctb.identityHostName}/realms/ctb";
        };
      }
      {
        apiVersion = "v1";
        kind = "ConfigMap";
        metadata = {
          name = oidcCaConfigMap;
          inherit namespace;
        };
        data."oidc-ca.pem" = builtins.readFile ../../certs/forgejo-ca.crt;
      }
      {
        apiVersion = "v1";
        kind = "Service";
        metadata = dashboardMetadata;
        spec = {
          ports = [
            {
              name = "http";
              port = 8080;
              targetPort = "http";
            }
          ];
          selector = dashboardLabels;
          type = "ClusterIP";
        };
      }
    ]
    ++ volumes ctb.dashboardSnapshot
    ++ volumes ctb.dashboardLiveExport
    ++ [
      {
        apiVersion = "apps/v1";
        kind = "Deployment";
        metadata = dashboardMetadata;
        spec = {
          replicas = 1;
          selector.matchLabels = dashboardLabels;
          strategy.type = "Recreate";
          template = {
            metadata.labels = dashboardLabels;
            spec = {
              automountServiceAccountToken = false;
              containers = [
                {
                  name = "dashboard";
                  image = ctb.dashboardImage;
                  imagePullPolicy = "IfNotPresent";
                  env =
                    [
                      {
                        name = "CTB_OIDC_CA_FILE";
                        value = "/etc/ctb/oidc-ca/oidc-ca.pem";
                      }
                      {
                        name = "CTB_PROJECT_ROOT";
                        value = "/var/lib/ctb";
                      }
                      {
                        name = "CTB_DASHBOARD_PUBLIC_ONLY";
                        value = "1";
                      }
                    ]
                    ++ lib.optional (dagsterOperatorSubject != null) {
                      name = "CTB_DAGSTER_OPERATOR_SUBJECT";
                      value = dagsterOperatorSubject;
                    }
                    ++ lib.optionals sql [
                      {
                        name = "CTB_DASHBOARD_SERVING_DSN_FILE";
                        value = "${sqlMount}/conninfo";
                      }
                    ];
                  envFrom = [{configMapRef.name = dashboardConfigMap;}];
                  ports = [
                    {
                      name = "http";
                      containerPort = 8080;
                    }
                  ];
                  livenessProbe = {
                    httpGet = healthCheck "/health/live";
                    periodSeconds = 10;
                    timeoutSeconds = 2;
                  };
                  readinessProbe = {
                    httpGet = healthCheck "/health/ready";
                    periodSeconds = 20;
                    timeoutSeconds = 15;
                  };
                  resources = {
                    limits = {
                      cpu = "1";
                      memory = "512Mi";
                    };
                    requests = {
                      cpu = "100m";
                      memory = "192Mi";
                    };
                  };
                  securityContext = {
                    allowPrivilegeEscalation = false;
                    capabilities.drop = ["ALL"];
                    readOnlyRootFilesystem = true;
                  };
                  volumeMounts =
                    [
                      {
                        name = "oidc-ca";
                        mountPath = "/etc/ctb/oidc-ca";
                        readOnly = true;
                      }
                      {
                        name = "curated";
                        mountPath = "/var/lib/ctb/var/data/curated";
                        readOnly = true;
                        subPath = "curated";
                      }
                      {
                        name = "curated";
                        mountPath = "/var/lib/ctb/var/contracts/odcs";
                        readOnly = true;
                        subPath = "odcs";
                      }
                      {
                        name = "tmp";
                        mountPath = "/tmp";
                      }
                    ]
                    ++ lib.mapAttrsToList (subPath: path: {
                      name = "curated";
                      inherit subPath;
                      mountPath = "/var/lib/ctb/var/${path}";
                      readOnly = true;
                    }) {
                      canonical = "data/canonical";
                      normalized = "data/normalized";
                      "provenance/raw-discovery" = "provenance/raw-discovery";
                      status = "status";
                      trade-state = "ingestion/bitvavo/trades";
                    }
                    ++ lib.optional sql {
                      name = "serving-tls";
                      mountPath = sqlMount;
                      readOnly = true;
                    };
                }
              ];
              securityContext =
                {
                  runAsGroup = 10001;
                  runAsNonRoot = true;
                  runAsUser = 10001;
                  seccompProfile.type = "RuntimeDefault";
                }
                // lib.optionalAttrs sql {fsGroup = 10001;};
              volumes =
                [
                  {
                    name = "oidc-ca";
                    configMap.name = oidcCaConfigMap;
                  }
                  {
                    name = "curated";
                    persistentVolumeClaim = {
                      claimName = curatedVolume;
                      readOnly = true;
                    };
                  }
                  {
                    name = "tmp";
                    emptyDir.sizeLimit = "64Mi";
                  }
                ]
                ++ lib.optional sql {
                  name = "serving-tls";
                  secret = {
                    secretName = "ctb-dashboard-serving";
                    # Root-owned, readable by fsGroup, and accepted by libpq.
                    defaultMode = 288; # 0440
                    items =
                      map (key: {
                        inherit key;
                        path = key;
                      }) [
                        "conninfo"
                        "client.crt"
                        "client.key"
                        "server-ca.crt"
                      ];
                  };
                };
            };
          };
        };
      }
      {
        apiVersion = "networking.k8s.io/v1";
        kind = "Ingress";
        metadata = dashboardMetadata;
        spec = {
          ingressClassName = "traefik";
          rules = [
            {
              host = ctb.hostName;
              http.paths = [
                {
                  path = "/";
                  pathType = "Prefix";
                  backend.service = {
                    name = dashboard;
                    port.name = "http";
                  };
                }
              ];
            }
          ];
        };
      }
    ];
}
