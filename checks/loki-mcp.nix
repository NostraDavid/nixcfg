let
  flake = builtins.getFlake (toString ../.);
  lib = flake.inputs.nixpkgs.lib;
  home = flake.darwinConfigurations.loki.config.home-manager.users.david;
  wodan = flake.nixosConfigurations.wodan.config.home-manager.users.david;
  work = (flake.lib.mkLoki {username = "work";}).config.home-manager.users.work;
  workMimir2 =
    (flake.lib.mkMimir2 {
      extraHomeModules = [flake.modules.homeManager.workstation];
    }).config;
  names =
    (import ../policy/lib.nix {
      inherit lib;
      root = ../.;
    }).requiredLocalMcpServers;
  packages = [
    "engrim"
    "dbhub"
    "chrome-devtools-mcp"
    "playwright-mcp"
    "mcp-nixos"
  ];
  pkgs = flake.legacyPackages.x86_64-linux;
  profiles =
    (lib.mapAttrs (_: host: host.config.home-manager.users.david)
      (lib.filterAttrs (_: host: host.config ? home-manager.users.david) flake.nixosConfigurations))
    // (lib.mapAttrs (_: host: host.config.home-manager.users.david) flake.darwinConfigurations)
    // (lib.mapAttrs (_: host: host.config) flake.homeConfigurations);
  allProfiles = builtins.attrValues profiles ++ [work workMimir2];
  linuxProfiles = builtins.attrValues (builtins.removeAttrs profiles (builtins.attrNames flake.darwinConfigurations)) ++ [workMimir2];
  nativeCodexProfiles = lib.getAttrs ["wodan" "frigg" "bragi"] profiles;
  hexSettingsLink = profile: name: section:
    lib.hasInfix "/dotfiles/hex-3.5.2/${section}.config/hex/${name}" (profile.xdg.configFile."hex/${name}".source.buildCommand or "");
in {
  realCodex = wodan.home.file.".local/bin/codex".source;
  # CBM allows only one cache per account. Run under a sandbox build user
  # so a live agent session cannot collide with the temporary fixture.
  testCodebaseMemory = pkgs.runCommand "test-codebase-memory" {} ''
    export HOME="$TMPDIR/home"
    mkdir -m 700 "$HOME"
    export CBM_CACHE_DIR="$HOME/cache" XDG_RUNTIME_DIR="$HOME" GIT_CONFIG_NOSYSTEM=1
    timeout 60 ${pkgs.nodejs}/bin/node ${./test-codebase-memory.mjs} \
      ${(flake.lib.unstableFor "x86_64-linux").mcporter}/lib/node_modules/mcporter/dist/index.js \
      ${wodan.home.file.".local/bin/codebase-memory".source} ${pkgs.git}/bin/git
    touch "$out"
  '';
  realOpenCode = pkgs.opencode-v2;
  clientWrappers = let
    stub = name:
      pkgs.writeScriptBin name ''
        #!${pkgs.python3}/bin/python
        import json, os, pathlib, sys
        pathlib.Path(os.environ["MCP_CAPTURE"]).write_text(json.dumps({
            "args": sys.argv[1:],
            "config": os.environ.get("OPENCODE_CONFIG_CONTENT"),
            "path": os.environ["PATH"],
            "sysconfigdata": os.environ.get("_PYTHON_SYSCONFIGDATA_NAME"),
        }))
      '';
    launchers = profile: darwin: let
      module = import ../features/mcp/_home.nix {
        config = lib.recursiveUpdate profile {
          # Keep settings commands inside the test's disposable working directory.
          home.homeDirectory = "./user home";
          xdg.configHome = "./user home/.config";
          xdg.dataHome = "./user home/.local/share";
          nixcfg.mcp.servers =
            lib.mapAttrs (name: server:
              lib.optionalAttrs (server ? command) {command = lib.getExe (stub name);})
            profile.nixcfg.mcp.servers;
        };
        inherit lib;
        inherit (flake) inputs;
        repoRoot = toString ../.;
        stable =
          pkgs
          // {
            mcp-nixos = stub "nixos";
            stdenv = pkgs.stdenv // {hostPlatform = pkgs.stdenv.hostPlatform // {isDarwin = darwin;};};
          };
        unstable = pkgs;
        local = {
          codex = stub "codex";
        };
      };
    in
      module.config.home.file;
    linux = launchers wodan false;
    macos = launchers home true;
  in
    pkgs.linkFarm "mcp-client-wrapper-tests" (
      lib.concatMap (platform:
        map (name: {
          name = "${platform}-${name}";
          path =
            (
              if platform == "linux"
              then linux
              else macos
            ).".local/bin/${name}".source;
        }) (["codex" "hex-apply-settings"] ++ lib.optional (platform == "linux") "mcp-wayland" ++ map (name: "mcp-${name}") names)) ["linux" "macos"]
    );
  python = pkgs.python3;
  servers = lib.getAttrs names home.nixcfg.mcp.servers;
  fixtureServers = {
    linux = lib.getAttrs names wodan.nixcfg.mcp.servers;
    macos = lib.getAttrs names home.nixcfg.mcp.servers;
  };
  profileServers = lib.mapAttrs (_: profile: lib.getAttrs names profile.nixcfg.mcp.servers) profiles;
  wodanLaunchers = pkgs.linkFarm "wodan-mcp-launchers" (map (name: {
    inherit name;
    path = wodan.home.file.".local/bin/${name}".source;
  }) ["codex-mcp-node-repl" "mcp-node-repl" "opencode-mcp-chrome-devtools" "opencode-mcp-nixos" "opencode-mcp-playwright" "wayland-mcp"]);
  checks = {
    codeGraphs = assert lib.all (profile: let
      package = lib.findFirst (p: (p.pname or "") == "codebase-memory-mcp") null profile.home.packages;
      codeUser =
        if package.system == "aarch64-darwin"
        then "Library/Application Support/Code/User"
        else ".config/Code/User";
      files = profile.home.file;
    in
      package
      != null
      && package.outPath == (flake.lib.unstableFor package.system).codebase-memory-mcp.outPath
      && profile.home.activation ? codebaseMemory
      && files ? ".local/bin/mcp-codebase-memory"
      && files ? ".t3/userdata/settings.json"
      && files.".omp/agent/mcp.json".source == files.".config/mcp/mcp.json".source
      && files ? "${codeUser}/mcp.json"
      && lib.all (client: files ? ".${client}/AGENTS.md") ["omp/agent" "codex" "config/opencode"])
    allProfiles; true;
    remoteServers = assert lib.all (profile:
      profile.nixcfg.mcp.servers.exa.url
      == "https://mcp.exa.ai/mcp?tools=web_search_exa,web_fetch_exa"
      && profile.nixcfg.mcp.servers.openaiDeveloperDocs.url == "https://developers.openai.com/mcp")
    allProfiles; true;
    workPackageSet = let
      loki = flake.darwinConfigurations.loki;
      module = import ../features/mcp/_home.nix {
        config = work;
        inherit lib;
        inherit (flake) inputs;
        repoRoot = toString ../.;
        stable = loki.pkgs;
        unstable = flake.lib.unstableFor "aarch64-darwin";
        local = builtins.removeAttrs loki.config.home-manager.extraSpecialArgs.local ["opencode-v2"];
      };
    in
      assert toString module.config.home.file.".local/bin/opencode".source == lib.getExe (loki.pkgs.callPackage ../pkgs/opencode-v2 {}); true;
    chromium = assert lib.all (profile: builtins.length (builtins.filter (package: (package.pname or "") == "chromium") profile.home.packages) <= 1) allProfiles; true;
    nativeCodex = assert lib.all (profile: lib.all (name: profile.home.file ? ".local/bin/${name}") ["codex-mcp-node-repl" "cua-repl"] && profile.home.activation ? codexBrowserRuntime && profile.home.file.".local/bin/mcp-node-repl".source == profile.home.file.".local/bin/codex-mcp-node-repl".source) (builtins.attrValues nativeCodexProfiles); true;
    clients = assert lib.all (profile: profile.home.file ? ".local/bin/codex" && profile.home.file ? ".local/bin/opencode" && lib.all (name: profile.nixcfg.mcp.servers ? ${name}) names) allProfiles; true;
    opencodeDesktop = let
      linux = flake.packages.x86_64-linux.opencode-v2-desktop;
      darwin = flake.packages.aarch64-darwin.opencode-v2-desktop;
      installed = package: profile:
        builtins.length (builtins.filter (p: (p.pname or null) == package.pname && p.outPath == package.outPath) profile.home.packages) == 1;
    in
      assert linux.version == pkgs.opencode-v2.version && darwin.version == linux.version;
      assert lib.all (installed linux) linuxProfiles;
      assert lib.all (installed darwin) [home work]; true;
    hexDotfiles = let
      shared = builtins.fromJSON (builtins.readFile ../dotfiles/hex-3.5.2/.config/hex/hex-settings.json);
      specific = builtins.fromJSON (builtins.readFile ../dotfiles/hex-3.5.2/wodan/.config/hex/hex-settings.local.json);
    in
      assert shared
      == {
        "transcription.model" = "parakeet_v3";
        "transcription.language" = "nl";
      };
      assert specific
      == {
        dictation_hotkey = "control+super+space";
        indicator_position = "hidden";
        transcription_device = "cpu";
      };
      assert hexSettingsLink wodan "hex-settings.local.json" "wodan/";
      assert lib.all (profile:
        hexSettingsLink profile "hex-settings.json" ""
        && hexSettingsLink profile "vocabulary.json" ""
        && profile.home.activation ? hexDotfiles)
      allProfiles; true;
    hexVocabulary =
      assert lib.all (profile: let
        watch = profile.systemd.user.paths.hex-vocabulary;
        apply = profile.home.file.".local/bin/hex-apply-settings".source;
      in
        watch.Path.PathChanged
        == "${profile.xdg.dataHome}/hex/local-api.json"
        && watch.Install.WantedBy == ["default.target"]
        && profile.systemd.user.services.hex-vocabulary.Service.ExecStart == ["${apply} --vocabulary-only"])
      linuxProfiles;
      assert lib.all (profile: let
        job = profile.launchd.agents.hex-vocabulary;
      in
        job.enable
        && job.config.WatchPaths == ["${profile.home.homeDirectory}/Library/Application Support/hex/local-api.json"]
        && job.config.ProgramArguments == [(toString profile.home.file.".local/bin/hex-apply-settings".source) "--vocabulary-only"])
      [home work]; true;
    hexModelJob =
      assert lib.all (profile:
        profile.programs.hex.enable
        && !profile.programs.hex.autostart
        && profile.programs.hex.installModel
        && !(profile.home.activation ? hexSettings)
        && profile.systemd.user.services.hex-model.Service.ExecStartPre == toString profile.home.file.".local/bin/hex-apply-settings".source
        && profile.systemd.user.services.hex-model.Install.WantedBy == ["default.target"])
      linuxProfiles;
      assert lib.all (profile: let
        job = profile.launchd.agents.hex-model;
      in
        job.enable
        && job.config.RunAtLoad
        && job.config.ProgramArguments == [(toString profile.home.file.".local/bin/hex-apply-settings".source) "--install-model"])
      [home work]; true;
    hexAcrossProfiles = assert lib.all (profile: let
      full = profile.home.file.".config/opencode/opencode.jsonc".enable or false;
      minimal = profile.home.file.".config/opencode/opencode.json".enable or false;
    in
      full
      != minimal
      && profile.nixcfg.mcp.servers.hex.args == ["mcp" "--meetings-dir" "${profile.xdg.dataHome}/hex-mcp/meetings"]
      && profile.home.file ? ".local/bin/hex"
      && profile.home.file ? ".local/bin/mcp-hex"
      && profile.home.activation ? hexMcpMeetings)
    allProfiles; true;
    hexDarwinCask = let
      inherit (flake.darwinConfigurations.loki.config) homebrew nix-homebrew;
    in
      assert nix-homebrew.taps."anomalyco/homebrew-tap" == flake.inputs.hex-tap;
      assert lib.any (cask: cask.name == "anomalyco/tap/hex" && cask.trusted) homebrew.casks; true;
    waylandLinux = assert lib.all (profile:
      profile.nixcfg.mcp.servers.wayland.args
      == ["--portal"]
      && profile.home.file.".local/bin/wayland-mcp".source == lib.getExe pkgs.wayland-mcp
      && profile.home.file ? ".local/bin/mcp-wayland")
    linuxProfiles; true;
    waylandDarwin = assert lib.all (profile:
      !(profile.nixcfg.mcp.servers ? wayland)
      && !(profile.home.file ? ".local/bin/wayland-mcp")
      && !(profile.home.file ? ".local/bin/mcp-wayland"))
    [home work]; true;
    sharedNoNodeRepl = assert lib.all (profile: !(profile.nixcfg.mcp.servers ? node_repl)) allProfiles; true;
    lokiNoNodeRepl = assert lib.all (profile: !(profile.nixcfg.mcp.servers ? node_repl) && !(profile.home.file ? ".local/bin/mcp-node-repl") && !(builtins.any (p: (p.name or "") == "mcp-node-repl") profile.home.packages)) [home work]; true;
    packages = assert lib.all (profile: lib.all (name: builtins.any (p: (p.pname or "") == name) profile.home.packages) packages) allProfiles; true;
    stableNixos = assert lib.all (profile:
      builtins.any (package:
        (package.pname or "")
        == "mcp-nixos"
        && builtins.elem (toString package) [
          (toString pkgs.mcp-nixos)
          (toString flake.darwinConfigurations.loki.pkgs.mcp-nixos)
        ])
      profile.home.packages
      && profile.home.file.".local/bin/mcp-nixos".source == profile.home.file.".local/bin/opencode-mcp-nixos".source)
    allProfiles; true;
    noHeadroom = assert lib.all (profile:
      !(profile.nixcfg.mcp.servers ? headroom)
      && !(profile.home.file ? ".local/bin/headroom")
      && !(profile.home.file ? ".local/bin/mcp-headroom")
      && !(profile.home.file ? ".codex/skills/hr")
      && !(builtins.any (p: (p.pname or "") == "headroom-ai") profile.home.packages))
    allProfiles; true;
    native = assert !(home.systemd.user.services ? ctx-history); assert builtins.any (p: (p.pname or "") == "ctx" && p.meta.platforms == ["aarch64-darwin" "x86_64-darwin" "x86_64-linux"]) home.home.packages; assert !(builtins.any (p: builtins.elem (p.pname or "") ["engram" "chatgpt" "blender-mcp"]) home.home.packages); true;
    database = assert lib.hasInfix "sqlite://${home.xdg.dataHome}/dbhub/local.sqlite" home.xdg.configFile."dbhub/local.toml".text; assert work.nixcfg.mcp.servers.dbhub.args == ["--transport" "stdio" "--config" "/Users/work/.config/dbhub/local.toml"]; true;
    browsers = assert home.nixcfg.mcp.servers.playwright.args == ["--headless" "--isolated" "--browser" "chrome"]; assert builtins.elem "--no-usage-statistics" home.nixcfg.mcp.servers.chrome-devtools.args; true;
    stableCommands = assert lib.all (profile:
      lib.all (name: let
        server = profile.nixcfg.mcp.servers.${name};
        relative = lib.removePrefix "${profile.home.homeDirectory}/" server.command;
      in
        lib.hasPrefix "${profile.home.homeDirectory}/.local/bin/" server.command && profile.home.file ? ${relative} && (profile.home.file.${relative}.enable or true) && !(lib.hasInfix "/nix/store/" (builtins.toJSON server)))
      (builtins.attrNames (lib.filterAttrs (_: server: server ? command) profile.nixcfg.mcp.servers)))
    allProfiles; true;
    portableServerPaths = assert lib.all (profile: lib.all (server: !(lib.hasInfix "/nix/store/" (builtins.toJSON server))) (builtins.attrValues profile.nixcfg.mcp.servers)) allProfiles; true;
  };
}
