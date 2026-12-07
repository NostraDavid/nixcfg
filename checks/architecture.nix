{
  root ? ../.,
  flake ? builtins.getFlake (toString root),
}: let
  inherit (flake.inputs.nixpkgs) lib;
  structural = import ../policy {
    inherit lib;
    inherit (flake.lib) den;
    root = flake.outPath;
  };
  homes =
    builtins.attrValues (lib.mapAttrs (_: home: home.config) flake.homeConfigurations)
    ++ lib.concatMap (system: builtins.attrValues (system.config.home-manager.users or {}))
    (builtins.attrValues flake.nixosConfigurations ++ builtins.attrValues flake.darwinConfigurations);
  configs = map (system: system.config) (builtins.attrValues flake.nixosConfigurations ++ builtins.attrValues flake.darwinConfigurations) ++ homes;
  homeSentinel = selected: config:
    (import ../policy/native.nix {
      inherit lib selected config;
      root = flake.outPath;
      graph = [];
      options = {};
      class = "homeManager";
    }).assertion;
  coverage =
    map (homeSentinel ["annotation" "mcp"]) homes
    ++ map (name: homeSentinel ["codex-browser"] flake.nixosConfigurations.${name}.config.home-manager.users.david) ["wodan" "frigg" "bragi"];
  coverageFailures = builtins.filter (entry: !entry.assertion) coverage;
  failures = lib.concatMap (config: builtins.filter (entry: !entry.assertion) config.assertions) configs;
in {
  cmux = let
    installed = packages: lib.any (p: (p.pname or "") == "cmux-tui") packages;
  in
    assert lib.all (system: installed system.config.environment.systemPackages) (builtins.attrValues flake.nixosConfigurations);
    assert installed flake.homeConfigurations.mimir2.config.home.packages;
    assert installed flake.darwinConfigurations.loki.config.home-manager.users.david.home.packages; true;
  diskUsageTools = let
    installed = packages:
      lib.all (name: lib.any (package: (package.pname or "") == name) packages) ["dfdu" "duls"];
  in
    assert lib.all (system: installed system.config.environment.systemPackages) (builtins.attrValues flake.nixosConfigurations);
    assert installed flake.homeConfigurations.mimir2.config.home.packages;
    assert installed flake.darwinConfigurations.loki.config.home-manager.users.david.home.packages; true;
  bootConfiguration = let
    donar = flake.nixosConfigurations.donar.config;
    whatpulse = donar.systemd.services.whatpulse-pcap-service.serviceConfig;
    localeAvailable = system:
      lib.all (home: let
        locale = home.programs.plasma.configFile.plasma-localerc.Formats.LC_TIME.value or null;
      in
        locale == null || builtins.elem "${locale}/UTF-8" system.config.i18n.supportedLocales)
      (builtins.attrValues (system.config.home-manager.users or {}));
  in
    assert donar.services.displayManager.defaultSession == "plasmax11";
    assert builtins.elem "plasmax11" donar.services.displayManager.sessionData.sessionNames;
    assert donar.services.tlp.settings.STOP_CHARGE_THRESH_BAT0 == 1;
    assert donar.powerManagement.cpuFreqGovernor == null;
    assert !(builtins.elem "cpufreq_schedutil" donar.boot.kernelModules);
    assert donar.services.libinput.mouse.scrollMethod == "none";
    assert donar.services.libinput.touchpad.scrollMethod == "twofinger";
    assert !donar.services.devmon.enable;
    assert lib.hasSuffix " --log-file ''" whatpulse.ExecStart;
    assert whatpulse.ProtectSystem == "strict";
    assert donar.home-manager.users.david.xdg.configFile ? "autostart/whatpulse.desktop";
    assert donar.home-manager.users.david.programs.plasma.configFile.bluedevilglobalrc.Adapters."F4:B3:01:11:B5:B5_powered".value;
    assert lib.hasInfix "Hidden=true" (builtins.readFile donar.home-manager.users.david.xdg.configFile."autostart/org.kde.discover.notifier.desktop".source);
    assert lib.all localeAvailable (builtins.attrValues flake.nixosConfigurations); true;
  wodanKeyboard = let
    wodan = flake.nixosConfigurations.wodan.config;
    home = wodan.home-manager.users.david;
    donar = flake.nixosConfigurations.donar.config.home-manager.users.david;
  in
    assert !(lib.hasInfix "grp:win_space_toggle" wodan.services.xserver.xkb.options);
    assert !(lib.hasInfix "grp:win_space_toggle" home.xdg.configFile."kxkbrc".text);
    assert home.programs.plasma.shortcuts."KDE Keyboard Layout Switcher"."Switch to Next Keyboard Layout" == ["Ctrl+Alt+Space" "Meta+Alt+K"];
    assert lib.hasInfix "grp:win_space_toggle" donar.xdg.configFile."kxkbrc".text; true;
  portableAgentSkills = let
    catalog = builtins.fromJSON (builtins.readFile ../dotfiles/agents/skills.json);
    homes = [
      flake.homeConfigurations.mimir2.config
      flake.darwinConfigurations.loki.config.home-manager.users.david
    ];
    clients = ["agents" "codex" "copilot" "config/opencode"];
    hasSkill = home: name: let
      alias = catalog.aliases.${name} or name;
      source = home.home.file.".agents/skills/${alias}".source;
    in
      lib.all (client:
        home.home.file ? ".${client}/skills/${alias}"
        && home.home.file.".${client}/skills/${alias}".source == source)
      clients
      && lib.hasInfix "/dotfiles/agents/.agents/${name}" (source.buildCommand or "");
  in
    assert lib.all (home:
      lib.all (name: hasSkill home name) (catalog.local ++ catalog.workflow)
      && home.home.file ? ".local/bin/generate_gitignore"
      && lib.hasInfix "/dotfiles/agents/.agents/gitignore/scripts/generate_gitignore.py" (home.home.file.".local/bin/generate_gitignore".source.buildCommand or ""))
    homes; true;
  homepage = let
    headlamp = lib.importJSON ../infra/network/headlamp.json;
    ctb = lib.importJSON ../infra/network/ctb.json;
    groups = [["Infrastructuur"] ["Diensten"] ["Apps"] ["Beheer"] ["Updates"] ["CTB"]];
    proxy = flake.nixosConfigurations.proxy.config;
    homepage = flake.nixosConfigurations.homepage.config;
    dashboard = homepage.services.homepage-dashboard;
    nitterFeed = homepage.systemd.services.homepage-nitter-feed;
    certs = flake.nixosConfigurations.certs.config;
    wodan = flake.nixosConfigurations.wodan.config;
  in
    assert dashboard.enable;
    assert homepage.networking.interfaces.ens18.ipv4.addresses
    == [
      {
        address = "192.168.2.103";
        prefixLength = 24;
      }
    ];
    assert dashboard.allowedHosts == "home.powerlan.empire,localhost:3000,127.0.0.1:3000";
    assert !dashboard.openFirewall;
    assert homepage.systemd.services.homepage-dashboard.environment.HOSTNAME == "0.0.0.0";
    assert !proxy.services.homepage-dashboard.enable;
    assert !homepage.services.caddy.enable;
    assert homepage.systemd.services.homepage-monitor-api.serviceConfig.IPAddressDeny == "any";
    assert homepage.systemd.services.homepage-monitor-api.serviceConfig.IPAddressAllow == "localhost";
    assert nitterFeed.serviceConfig.DynamicUser;
    assert nitterFeed.serviceConfig.StateDirectory == "homepage-nitter-feed";
    assert nitterFeed.serviceConfig.RestrictAddressFamilies == ["AF_INET" "AF_INET6"];
    assert lib.hasInfix "http://127.0.0.1:3002/posts.json" (builtins.toJSON dashboard.services);
    assert builtins.map builtins.attrNames dashboard.settings.layout == groups;
    assert builtins.map builtins.attrNames dashboard.services == groups;
    assert lib.any (tile:
      (tile.Dashboard.href or null)
      == "https://${ctb.hostName}/"
      && (tile.Dashboard.siteMonitor or null) == "https://${ctb.hostName}/health/ready")
    (lib.last dashboard.services).CTB;
    assert lib.any (group: lib.any (tile: (tile.Woodpecker.href or null) == "https://ci.powerlan.empire/") (group.Diensten or [])) dashboard.services;
    assert lib.any (group:
      lib.any (tile:
        (tile.Headlamp.href or null)
        == "https://${headlamp.hostName}/"
        && (tile.Headlamp.siteMonitor or null) == tile.Headlamp.href)
      (group.Infrastructuur or []))
    dashboard.services;
    assert builtins.elem "-/run/homepage-monitor/credentials.env" homepage.systemd.services.homepage-dashboard.serviceConfig.EnvironmentFile;
    assert !(proxy.systemd.services ? pihole-tls-publish);
    assert !(wodan.systemd.services ? pihole-tls-publish);
    assert !(wodan.systemd.services ? pihole-tls-report);
    assert wodan.home-manager.users.david.systemd.user.services ? pihole-tls-watch;
    assert certs.systemd.services ? pihole-tls-publish;
    assert certs.systemd.services ? pihole-tls-report;
    assert certs.services.caddy.enable;
    assert certs.systemd.services.caddy.unitConfig.ConditionPathExists == "/srv/certs/caddy/.local/share/caddy/pki/authorities/local/root.key";
    assert lib.hasInfix "-s 192.168.2.111 -p tcp --dport 8443" certs.networking.firewall.extraCommands;
    assert lib.hasInfix "-s 192.168.2.111 -p tcp --dport 3000" homepage.networking.firewall.extraCommands;
    assert lib.hasInfix "reverse_proxy 192.168.2.103:3000" proxy.services.caddy.virtualHosts."home.powerlan.empire".extraConfig;
    assert lib.hasInfix "https://192.168.2.113:8443/acme/local/directory" proxy.services.caddy.virtualHosts."home.powerlan.empire".extraConfig; true;
  woodpecker = let
    network = lib.importJSON ../infra/network/woodpecker.json;
    ci = flake.nixosConfigurations.woodpecker.config;
    server = ci.services.woodpecker-server;
    agent = ci.services.woodpecker-agents.agents.local;
    proxy = flake.nixosConfigurations.proxy.config.services.caddy.virtualHosts;
    ca = flake.nixosConfigurations.certs.config.services.caddy.virtualHosts."https://192.168.2.113:8443";
    forgejo = flake.nixosConfigurations.forgejo.config.services.forgejo;
  in
    assert server.enable && agent.enable && ci.virtualisation.docker.enable;
    assert server.package.version == agent.package.version;
    assert server.environment.WOODPECKER_OPEN == "false";
    assert server.environment.WOODPECKER_SERVER_ADDR == "127.0.0.1:8000";
    assert server.environment.WOODPECKER_GRPC_ADDR == agent.environment.WOODPECKER_SERVER;
    assert agent.environment.WOODPECKER_BACKEND_DOCKER_VOLUMES == "/etc/ssl/certs/ca-certificates.crt:/etc/ssl/certs/ca-certificates.crt:ro";
    assert ci.fileSystems."/srv/woodpecker".noCheck;
    assert builtins.elem "srv-woodpecker.mount" ci.systemd.services.woodpecker-server.bindsTo;
    assert builtins.elem "srv-woodpecker.mount" ci.systemd.services.docker.bindsTo;
    assert builtins.elem "woodpecker-job-network.service" ci.systemd.services.docker.requires;
    assert builtins.elem "woodpecker-job-network.service" ci.systemd.services.docker.after;
    assert builtins.elem "forgejo-ca.crt" (map builtins.baseNameOf ci.security.pki.certificateFiles);
    assert proxy.${network.hostName}.logFormat == null;
    assert lib.hasInfix "/srv/proxy/woodpecker-backend-root.crt" proxy.${network.hostName}.extraConfig;
    assert lib.hasInfix "remote_ip ${network.address}" proxy."proxmox.powerlan.empire".extraConfig;
    assert lib.hasInfix network.hostName ca.extraConfig;
    assert forgejo.settings.webhook.ALLOWED_HOST_LIST == "external,${network.hostName}"; true;
  headlampDashboard = let
    network = lib.importJSON ../infra/network/headlamp.json;
    node = flake.nixosConfigurations.k3s.config;
    proxy = flake.nixosConfigurations.proxy.config.services.caddy.virtualHosts;
    ca = flake.nixosConfigurations.certs.config.services.caddy.virtualHosts."https://192.168.2.113:8443";
    manifests = node.services.k3s.manifests.headlamp.content;
    deployment = builtins.head (builtins.filter (item: item.kind == "Deployment") manifests);
    ingress = builtins.head (builtins.filter (item: item.kind == "Ingress") manifests);
    pod = deployment.spec.template.spec;
    web = builtins.head pod.containers;
    auth = builtins.fromJSON node.environment.etc."kubernetes/headlamp-authentication.json".text;
    jwt = builtins.head auth.jwt;
    roles = builtins.filter (item: builtins.elem item.kind ["Role" "ClusterRole"]) manifests;
    bindings = builtins.filter (item: builtins.elem item.kind ["RoleBinding" "ClusterRoleBinding"]) manifests;
    metadata = builtins.fromJSON (builtins.readFile ../features/k3s/headlamp-oidc.json);
  in
    assert builtins.attrNames metadata == ["client_id" "issuer"];
    assert jwt.issuer.url == "https://openbao.powerlan.empire/v1/identity/oidc/provider/k3s";
    assert jwt.issuer.audiences == [metadata.client_id];
    assert jwt.issuer.certificateAuthority == builtins.readFile ../certs/forgejo-ca.crt;
    assert lib.any (rule: lib.hasInfix "endsWith" rule.expression && lib.hasInfix "-adm" rule.expression) jwt.claimValidationRules;
    assert lib.any (rule: lib.hasInfix "grp-infra-admin" rule.expression) jwt.claimValidationRules;
    assert jwt.claimMappings.username.prefix == "freeipa:";
    assert jwt.claimMappings.groups.prefix == "freeipa:";
    assert pod.securityContext.runAsNonRoot;
    assert web.securityContext.readOnlyRootFilesystem;
    assert !web.securityContext.allowPrivilegeEscalation;
    assert web.imagePullPolicy == "Never";
    assert builtins.elem "-oidc-use-pkce" web.args;
    assert builtins.elem "-oidc-callback-url=https://${network.hostName}/oidc-callback" web.args;
    assert map (rule: rule.host) ingress.spec.rules == [network.hostName];
    assert builtins.elem "-unsafe-use-service-account-token=false" web.args;
    assert !(lib.any (arg: lib.hasInfix "skip-tls-verify" arg || lib.hasInfix "client-secret" arg) web.args);
    assert lib.all (binding: lib.all (subject: subject.kind == "Group" && subject.name == "freeipa:grp-infra-admin") binding.subjects) bindings;
    assert lib.all (role: lib.all (rule: !(lib.any (name: builtins.elem name ["*" "secrets" "pods/exec" "clusterroles" "clusterrolebindings"]) rule.resources)) role.rules) roles;
    assert lib.all (role: role.kind != "Role" || role.metadata.namespace == "apps-poc") roles;
    assert lib.any (item: item.kind == "Middleware" && item.spec.headers.customRequestHeaders."X-Forwarded-Proto" == "https") manifests;
    assert proxy.${network.hostName}.logFormat == null;
    assert lib.hasInfix "query errors=*" proxy.${network.hostName}.extraConfig;
    assert lib.hasInfix "HTML 403" proxy.${network.hostName}.extraConfig;
    assert lib.hasInfix "reverse_proxy 192.168.2.106:8080" proxy.${network.hostName}.extraConfig;
    assert lib.hasInfix "domains ${network.hostName} " ca.extraConfig;
    assert !(lib.hasInfix network.legacyHostName ca.extraConfig);
    assert !(builtins.hasAttr network.legacyHostName proxy);
    assert proxy."http://${network.legacyHostName}".extraConfig == "abort";
    assert proxy."http://${network.legacyHostName}".logFormat == null;
    assert !(builtins.hasAttr "https://${network.legacyHostName}" proxy); true;
  k3sPoc = let
    node = flake.nixosConfigurations.k3s.config;
    manifests = node.services.k3s.manifests.poc.content;
    deployment = builtins.head (builtins.filter (item: item.kind == "Deployment") manifests);
    ingress = builtins.head (builtins.filter (item: item.kind == "Ingress") manifests);
    ctb = lib.importJSON ../infra/network/ctb.json;
    pod = deployment.spec.template.spec;
    agent = builtins.elemAt pod.containers 1;
    policy = builtins.readFile ../features/k3s/policy.hcl;
  in
    assert node.services.k3s.enable;
    assert lib.versionAtLeast node.services.k3s.package.version "1.36.5";
    assert node.services.k3s.disable == ["servicelb"];
    assert (builtins.fromJSON node.services.k3s.manifests.traefik-config.content.spec.valuesContent).ports.traefik.port == 9000;
    assert builtins.elem "--secrets-encryption-provider=secretbox" node.services.k3s.extraFlags;
    assert node.fileSystems."/var/lib/rancher/k3s".device == "/dev/disk/by-label/k3s-state";
    assert lib.all (rule: rule.host != ctb.hostName && rule.host != ctb.previewHostName) ingress.spec.rules;
    assert !pod.automountServiceAccountToken;
    assert pod.securityContext.runAsNonRoot;
    assert lib.all (container: container.securityContext.readOnlyRootFilesystem && !container.securityContext.allowPrivilegeEscalation && container.imagePullPolicy == "Never") pod.containers;
    assert !(lib.any (mount: mount.name == "identity") (builtins.head pod.containers).volumeMounts);
    assert lib.any (mount: mount.name == "identity") agent.volumeMounts;
    assert lib.hasInfix "services/data/k3s/poc" policy;
    assert !(lib.hasInfix "services/data/*" policy);
    assert !(lib.any (item: item.kind == "Secret") manifests); true;
  ctbGuests = let
    ctb = lib.importJSON ../infra/network/ctb.json;
    data = flake.nixosConfigurations.ctb-data.config;
    identity = flake.nixosConfigurations.ctb-keycloak.config;
    k3s = flake.nixosConfigurations.k3s.config;
    objects = k3s.services.k3s.manifests.ctb-dashboard.content;
    one = kind: builtins.head (builtins.filter (obj: obj.kind == kind) objects);
    pod = (one "Deployment").spec.template.spec;
    container = builtins.head pod.containers;
    liveVolume = builtins.head (builtins.filter (obj: obj.kind == "PersistentVolume" && obj.spec.nfs.path == "/${ctb.dashboardLiveExport}") objects);
    claim = builtins.head (builtins.filter (volume: volume.name == "curated") pod.volumes);
  in
    assert data.fileSystems."/srv/ctb-data".device == "/dev/disk/by-uuid/${ctb.dataVolumeUuid}";
    assert identity.fileSystems."/srv/ctb-identity".device == "/dev/disk/by-uuid/${ctb.identityVolumeUuid}";
    assert data.services.ctb-data-vm.k3sNodeIPv4 == ["192.168.2.106"];
    assert data.systemd.services.ctb-producer.serviceConfig.User == "ctb-producer";
    assert data.systemd.services.ctb-producer.unitConfig.AssertPathIsMountPoint == "/srv/ctb-data";
    assert identity.services.postgresql.settings.listen_addresses == "";
    assert identity.services.keycloak.database.host == "/run/postgresql";
    assert identity.services.keycloak.database.passwordFile == null;
    assert identity.services.keycloak.settings.http-host == "127.0.0.1";
    assert identity.services.keycloak.settings.hostname == "https://${ctb.identityHostName}";
    assert (one "Ingress").spec.rules
    == [
      {
        host = ctb.hostName;
        http.paths = [
          {
            path = "/";
            pathType = "Prefix";
            backend.service = {
              name = "ctb-dashboard";
              port.name = "http";
            };
          }
        ];
      }
    ];
    assert (one "PersistentVolume").spec.nfs
    == {
      server = ctb.dataAddress;
      path = "/${ctb.dashboardSnapshot}";
      readOnly = true;
    };
    assert liveVolume.spec.nfs.readOnly && liveVolume.spec.nfs.server == ctb.dataAddress;
    assert claim.persistentVolumeClaim
    == {
      claimName = liveVolume.metadata.name;
      readOnly = true;
    };
    assert builtins.elem "lookupcache=none" liveVolume.spec.mountOptions;
    assert data.systemd.services.ctb-snapshot-publish.serviceConfig.PrivateNetwork;
    assert data.systemd.timers.ctb-snapshot-publish.timerConfig.OnCalendar == "*-*-* *:0/2:15";
    assert container.image == ctb.dashboardImage && container.securityContext.readOnlyRootFilesystem;
    assert !data.services.openssh.openFirewall && !identity.services.openssh.openFirewall; true;
  certificateTrust = let
    blacklist = pkgs: import ../nix/ca-blacklist.nix pkgs.cacert.version;
    systems = builtins.attrValues flake.nixosConfigurations ++ builtins.attrValues flake.darwinConfigurations;
    standaloneHomes = builtins.filter (home: home.config.targets.genericLinux.enable) (builtins.attrValues flake.homeConfigurations);
    homepage = flake.nixosConfigurations.homepage.config;
    homepageEnvironment = homepage.systemd.services.homepage-dashboard.environment;
  in
    assert homepage.services.homepage-dashboard.enable;
    assert homepageEnvironment.HOSTNAME == "0.0.0.0";
    assert homepageEnvironment.NODE_OPTIONS == "--use-openssl-ca";
    assert homepageEnvironment.SSL_CERT_FILE == "/etc/ssl/certs/ca-certificates.crt";
    assert homepageEnvironment.SSL_CERT_DIR == toString flake.nixosConfigurations.homepage.pkgs.emptyDirectory;
    assert lib.all (system: lib.all (name: builtins.elem name system.config.security.pki.caCertificateBlacklist) (blacklist system.pkgs)) systems;
    assert lib.all (system: system.config.security.pki.installCACerts) (builtins.attrValues flake.darwinConfigurations);
    assert lib.all (system: system.config.environment.variables.SSL_CERT_FILE == "/etc/ssl/certs/ca-certificates.crt") (builtins.attrValues flake.darwinConfigurations);
    assert lib.all (system: system.config.environment.variables.SSL_CERT_DIR == toString system.pkgs.emptyDirectory) systems;
    assert lib.all (system: system.config.environment.variables.NIX_SSL_CERT_FILE == "/etc/ssl/certs/ca-certificates.crt" && system.config.environment.variables.REQUESTS_CA_BUNDLE == "/etc/ssl/certs/ca-certificates.crt" && system.config.environment.variables.PIP_CERT == "/etc/ssl/certs/ca-certificates.crt") systems;
    assert lib.all (system: lib.versionAtLeast system.pkgs.uv.version "0.13.5") systems;
    assert lib.all (home: lib.hasSuffix "-ca/bin/python3" (toString home.home.file.".local/bin/python3".source)) homes;
    assert lib.all (home: let
      bundle = "${home.pkgs.cacert.override {blacklist = blacklist home.pkgs;}}/etc/ssl/certs/ca-bundle.crt";
    in
      home.config.home.sessionVariables.SSL_CERT_FILE
      == bundle
      && home.config.home.sessionVariables.NIX_SSL_CERT_FILE == bundle
      && home.config.home.sessionVariables.REQUESTS_CA_BUNDLE == bundle)
    standaloneHomes; true;
  structure =
    if structural.valid
    then true
    else throw structural.assertion.message;
  coverage =
    if coverageFailures == []
    then true
    else throw (lib.concatMapStringsSep "\n" (entry: entry.message) coverageFailures);
  effective =
    if failures == []
    then true
    else throw (lib.concatMapStringsSep "\n" (entry: entry.message) failures);
}
