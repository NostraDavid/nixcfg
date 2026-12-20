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
  nixDaemonTrust = assert lib.all (host: let
    settings = host.config.nix.settings;
  in
    settings.trusted-users
    == ["root"]
    && settings.require-sigs
    && lib.elem "https://thaumatorium.cachix.org?priority=1" settings.extra-substituters
    && lib.any (lib.hasPrefix "thaumatorium.cachix.org-1:") settings.extra-trusted-public-keys)
  (builtins.attrValues flake.nixosConfigurations); true;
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
  wisprFlow = let
    installed = home: lib.any (p: (p.pname or null) == "wispr-flow") home.home.packages;
    onHost = config: installed config.home-manager.users.david;
    inherit (flake.nixosConfigurations.wodan.config.virtualisation) vmVariant vmVariantWithBootLoader;
  in
    assert lib.all (name: onHost flake.nixosConfigurations.${name}.config) ["bragi" "donar" "frigg" "wodan"];
    assert !(onHost vmVariant || onHost vmVariantWithBootLoader);
    assert !(installed flake.homeConfigurations.mimir2.config || onHost flake.darwinConfigurations.loki.config); true;
  bootConfiguration = let
    donar = flake.nixosConfigurations.donar.config;
    wodan = flake.nixosConfigurations.wodan.config;
    whatpulse = donar.systemd.services.whatpulse-pcap-service.serviceConfig;
    localeAvailable = system:
      lib.all (home: let
        locale = home.programs.plasma.configFile.plasma-localerc.Formats.LC_TIME.value or null;
      in
        locale == null || builtins.elem "${locale}/UTF-8" system.config.i18n.supportedLocales)
      (builtins.attrValues (system.config.home-manager.users or {}));
  in
    assert !wodan.virtualisation.waydroid.enable;
    assert !wodan.networking.modemmanager.enable && !wodan.networking.wireless.enable;
    assert lib.elem "ath12k_wifi7" wodan.boot.blacklistedKernelModules;
    assert !lib.any (lib.hasPrefix "/var/lib/kubelet/pods/") (builtins.attrNames wodan.fileSystems);
    assert wodan.networking.networkmanager.ensureProfiles.profiles ? lab-bridge;
    assert lib.all (name: lib.any (p: (p.pname or null) == name) wodan.home-manager.users.david.home.packages) ["kclock" "fd" "fsearch"];
    assert donar.services.tlp.settings.STOP_CHARGE_THRESH_BAT0 == 1;
    assert donar.powerManagement.cpuFreqGovernor == null;
    assert !(builtins.elem "cpufreq_schedutil" donar.boot.kernelModules);
    assert donar.services.libinput.mouse.scrollMethod == "none";
    assert donar.services.libinput.touchpad.scrollMethod == "twofinger";
    assert !donar.services.devmon.enable;
    assert lib.hasSuffix " --log-file ''" whatpulse.ExecStart;
    assert whatpulse.ProtectSystem == "strict";
    assert donar.home-manager.users.david.xdg.configFile ? "autostart/whatpulse.desktop";
    assert donar.home-manager.users.david.programs.plasma.configFile.bluedevilglobalrc.Adapters."02:00:00:00:00:02_powered".value;
    assert lib.hasInfix "Hidden=true" (builtins.readFile donar.home-manager.users.david.xdg.configFile."autostart/org.kde.discover.notifier.desktop".source);
    assert lib.all localeAvailable (builtins.attrValues flake.nixosConfigurations); true;
  plasmaSessions = let
    wodan = flake.nixosConfigurations.wodan.config;
    drm = wodan.systemd.services.nvidia-drm;
    checkSession = name: let
      host = flake.nixosConfigurations.${name};
      dm = host.config.services.displayManager;
    in
      dm.sddm.enable
      && dm.defaultSession == "plasma"
      && dm.autoLogin.enable
      && dm.sessionData.autologinSession == dm.defaultSession
      && lib.elem dm.defaultSession dm.sessionData.sessionNames
      # A SessionDir override can hide the only Plasma session from SDDM.
      && !(dm.sddm.settings ? Wayland.SessionDir || dm.sddm.settings ? X11.SessionDir)
      && host.config.programs.xwayland.enable
      # KDE bug 281270 requires KIO to flush removable media before completing a move.
      && lib.versionAtLeast host.pkgs.kdePackages.kio.version "6.32.0";
  in
    assert lib.all checkSession ["wodan" "donar" "frigg"];
    assert wodan.services.xserver.enable;
    assert !(lib.elem "nvidia_drm" wodan.boot.kernelModules);
    assert lib.all (client: lib.elem client drm.wantedBy && lib.elem client drm.before) [
      "display-manager.service"
      "nvidia-persistenced.service"
    ];
    assert !(wodan.virtualisation.vmVariant.systemd.services ? nvidia-drm);
    assert !wodan.services.xrdp.enable && !(lib.elem 3389 wodan.networking.firewall.allowedTCPPorts); true;
  wodanKeyboard = let
    wodan = flake.nixosConfigurations.wodan.config;
    home = wodan.home-manager.users.david;
    donar = flake.nixosConfigurations.donar.config.home-manager.users.david;
    hex = home.programs.plasma.configFile.kglobalshortcutsrc."anomaly.hex";
  in
    assert !(lib.hasInfix "grp:win_space_toggle" wodan.services.xserver.xkb.options);
    assert !(lib.hasInfix "grp:win_space_toggle" home.xdg.configFile."kxkbrc".text);
    assert home.programs.plasma.shortcuts."KDE Keyboard Layout Switcher"."Switch to Next Keyboard Layout" == ["Ctrl+Alt+Space" "Meta+Alt+K"];
    assert lib.hasPrefix "Meta+Ctrl+Space," hex.dictation-CTRL-LOGO-space.value;
    assert lib.hasPrefix "Ctrl+Alt+V," hex.paste-last-CTRL-ALT-v.value;
    assert lib.hasPrefix "F9," hex.capture-F9.value;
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
  wodanSecrets = let
    home = flake.nixosConfigurations.wodan.config.home-manager.users.david;
    services = home.systemd.user.services;
    secret = home.sops.secrets.openbao-maintenance;
    ordered = name: let
      inherit (services.${name}) Unit;
    in
      lib.elem "sops-nix.service" Unit.Requires && lib.elem "sops-nix.service" Unit.After;
  in
    assert lib.count (h: h.systemd.user.services ? sops-nix) homes == 1;
    assert services.sops-nix.Unit.ConditionPathExists == secret.sopsFile;
    assert secret.mode == "0400" && secret.path == "${home.home.homeDirectory}/.ssh/openbao-maintenance";
    assert lib.all ordered ["openbao-watch" "openbao-backup" "openbao-tls" "homepage-backup-report"]; true;
  wodanPiholeTls = let
    wodan = flake.nixosConfigurations.wodan.config;
  in
    assert !(wodan.systemd.services ? pihole-tls-publish);
    assert !(wodan.systemd.services ? pihole-tls-report);
    assert wodan.home-manager.users.david.systemd.user.services ? pihole-tls-watch; true;
  certificateTrust = let
    blacklist = pkgs: import ../nix/ca-blacklist.nix pkgs.cacert.version;
    systems = builtins.attrValues flake.nixosConfigurations ++ builtins.attrValues flake.darwinConfigurations;
    standaloneHomes = builtins.filter (home: home.config.targets.genericLinux.enable) (builtins.attrValues flake.homeConfigurations);
  in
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
