{
  config,
  inputs,
  lib,
  local,
  repoRoot,
  stable,
  unstable,
  ...
}: let
  bin = "${config.home.homeDirectory}/.local/bin";
  darwin = stable.stdenv.hostPlatform.isDarwin;
  codeUser =
    if darwin
    then "Library/Application Support/Code/User"
    else ".config/Code/User";
  dotfile = path: config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/${path}";
  codebaseMemory = stable.writeShellScript "codebase-memory" ''
    export PATH=${lib.makeBinPath [unstable.git stable.coreutils]}:"$PATH"
    exec ${stable.python3}/bin/python3 -I ${./codebase-memory.py} \
      ${lib.getExe unstable.codebase-memory-mcp} "$@"
  '';
  hexMeetings = "${config.xdg.dataHome}/hex-mcp/meetings";
  hexConfig = "${config.xdg.configHome}/hex";
  hexSupport =
    if darwin
    then "${config.home.homeDirectory}/Library/Application Support/hex"
    else "${config.xdg.dataHome}/hex";
  hexReady = "${hexSupport}/local-api.json";
  hex =
    if darwin
    then config.lib.file.mkOutOfStoreSymlink "/Applications/Hex.app/Contents/MacOS/hex"
    else lib.getExe config.programs.hex.package;
  hexApply = stable.writeShellScript "hex-apply-settings" ''
    set -eo pipefail
    ${lib.optionalString (!darwin) "export HEX_APPLICATION_SUPPORT_DIR=${lib.escapeShellArg hexSupport}"}
    hex=${lib.escapeShellArg "${bin}/hex"}
    config=${lib.escapeShellArg hexConfig}
    if [[ "''${1:-}" != "--vocabulary-only" ]]; then
      "$hex" settings apply "$config/hex-settings.json"
      if [[ -f "$config/hex-settings.local.json" ]]; then
        "$hex" settings apply "$config/hex-settings.local.json"
      fi
    fi

    # Only the running app accepts vocabulary edits. Its add command merges
    # spellings case-insensitively without replacing the user's own entries.
    if "$hex" vocabulary list --json >/dev/null; then
      ${lib.getExe unstable.jq} --slurp --raw-output0 '
        def word: type == "string" and test("\\S") and length <= 64 and index("\u0000") == null;
        def entry: (.term | word) and ((has("sounds_like") | not) or
          (.sounds_like | type == "array" and length <= 16 and all(.[]; word and (contains(",") | not))));
        if length == 1 and (.[0] | type == "array" and all(.[]; entry))
        then .[0][] | .term, ((.sounds_like // []) | join(","))
        else error("Invalid Hex vocabulary: expected terms and optional sounds_like arrays")
        end
      ' "$config/vocabulary.json" |
        while IFS= read -r -d "" term && IFS= read -r -d "" spellings; do
          "$hex" vocabulary add --sounds-like="$spellings" -- "$term" </dev/null >/dev/null
        done
    elif [[ $? != 3 ]]; then
      echo "Could not read the Hex vocabulary" >&2
      exit 1
    fi

    if [[ "''${1:-}" == "--install-model" ]]; then
      exec "$hex" model install
    fi
  '';
  nixosMcp = stable.writeShellScript "mcp-nixos" ''
    # Python treats an empty override as a module name instead of using its default.
    if [[ -z "''${_PYTHON_SYSCONFIGDATA_NAME:-}" ]]; then
      unset _PYTHON_SYSCONFIGDATA_NAME
    fi
    exec ${lib.getExe stable.mcp-nixos} "$@"
  '';
  nodeRepl = stable.writeShellScriptBin "mcp-node-repl" ''
    export NODE_REPL_NATIVE_PIPE_CONNECT_TIMEOUT_MS=1000
    export NODE_REPL_NODE_MODULE_DIRS="${local.chatgpt}/lib/chatgpt/resources/cua_node/lib/node_modules"
    export NODE_REPL_NODE_PATH="${local.chatgpt}/lib/chatgpt/resources/cua_node/bin/node"
    exec "${local.chatgpt}/lib/chatgpt/resources/cua_node/bin/node_repl" "$@"
  '';
  browserArgs =
    [
      "--headless"
      "--isolated"
    ]
    ++ lib.optionals (!darwin) [
      "--executable-path"
      "${bin}/chromium"
    ];
  browserServers = {
    nixos.command = "${bin}/mcp-nixos";
    playwright = {
      command = "${bin}/playwright-mcp";
      args =
        browserArgs
        ++ lib.optionals darwin [
          "--browser"
          "chrome"
        ];
    };
    chrome-devtools = {
      command = "${bin}/chrome-devtools-mcp";
      args =
        browserArgs
        ++ [
          "--no-usage-statistics"
          "--no-performance-crux"
        ];
    };
  };

  servers =
    browserServers
    // lib.optionalAttrs (!darwin) {
      wayland = {
        command = "${bin}/wayland-mcp";
        args = ["--portal"];
      };
    }
    // {
      codebase-memory.command = "${bin}/codebase-memory";
      exa = {
        url = "https://mcp.exa.ai/mcp?tools=web_search_exa,web_fetch_exa";
        description = "Search the public web and read web pages; anonymous access with rate limits";
      };
      openaiDeveloperDocs = {
        url = "https://developers.openai.com/mcp";
        description = "Official OpenAI and Codex documentation";
      };
      dbhub = {
        command = "${bin}/dbhub";
        args = [
          "--transport"
          "stdio"
          "--config"
          "${config.xdg.configHome}/dbhub/local.toml"
        ];
      };
      hex = {
        command = "${bin}/hex";
        args = [
          "mcp"
          "--meetings-dir"
          hexMeetings
        ];
      };
    };
  localServers = lib.filterAttrs (_: server: server ? command) config.nixcfg.mcp.servers;
  wrappers =
    lib.mapAttrsToList (name: server:
      stable.writeShellScriptBin "mcp-${name}" ''
        exec ${lib.escapeShellArg server.command} ${lib.escapeShellArgs (server.args or [])} "$@"
      '')
    (builtins.removeAttrs localServers ["nixos"]);
  codex = stable.writeShellScript "codex" ''
    export PATH="$HOME/.local/bin:$PATH"
    # Portable homes may own their Codex config outside nixcfg.
    if ! ${stable.gnugrep}/bin/grep -qsF '[mcp_servers.codebase-memory]' "''${CODEX_HOME:-$HOME/.codex}/config.toml"; then
      set -- --config 'mcp_servers.codebase-memory.command="${bin}/mcp-codebase-memory"' "$@"
    fi
    exec ${lib.getExe local.codex} \
      ${lib.optionalString darwin "--config mcp_servers.node_repl.enabled=false --config mcp_servers.wayland.enabled=false"} \
      "$@"
  '';
in {
  imports =
    if darwin
    then [
      {
        launchd.agents.hex-vocabulary = {
          enable = true;
          config = {
            ProgramArguments = ["${hexApply}" "--vocabulary-only"];
            WatchPaths = [hexReady];
            ProcessType = "Background";
          };
        };
        launchd.agents.hex-model = {
          enable = true;
          config = {
            ProgramArguments = ["${hexApply}" "--install-model"];
            ProcessType = "Background";
            RunAtLoad = true;
            KeepAlive.SuccessfulExit = false;
            ThrottleInterval = 120;
          };
        };
      }
    ]
    else [
      inputs.hex.homeManagerModules.hex
      {
        programs.hex = {
          enable = true;
          installModel = true;
        };
        systemd.user = {
          services.hex-model.Service.ExecStartPre = "${hexApply}";
          # Hex publishes this file at startup, including manual GUI launches.
          paths.hex-vocabulary = {
            Unit.Description = "Watch for Hex startup";
            Path.PathChanged = hexReady;
            Install.WantedBy = ["default.target"];
          };
          services.hex-vocabulary = {
            Unit.Description = "Merge shared vocabulary into Hex";
            Service = {
              Type = "oneshot";
              ExecStart = "${hexApply} --vocabulary-only";
            };
          };
        };
      }
    ];

  options.nixcfg.mcp = {
    servers = lib.mkOption {
      type = lib.types.attrsOf lib.types.attrs;
      default = {};
      description = "Shared MCP server commands and arguments for client launchers.";
    };
  };
  config = {
    nixcfg = {
      agentMemory.provider = lib.mkDefault "engrim";
      mcp = {
        servers =
          lib.mapAttrs (_: server:
            builtins.removeAttrs server [
              "startup_timeout_sec"
            ])
          servers;
      };
    };
    home = {
      sessionPath = [
        bin
      ];
      packages =
        [
          local.chrome-devtools-mcp
          local.dbhub
          unstable.codebase-memory-mcp
          stable.mcp-nixos # Stable pairs FastMCP with a compatible MCP SDK.
          unstable.playwright-mcp
        ]
        ++ lib.optional (!darwin) nodeRepl
        ++ wrappers;
      file =
        {
          ".local/bin/codex".source = codex;
          ".local/bin/codebase-memory".source = codebaseMemory;
          ".local/bin/opencode".source = lib.getExe (stable.callPackage ../../pkgs/opencode-v2 {});
          ".local/bin/mcp-nixos".source = nixosMcp;
          ".local/bin/playwright-mcp".source = lib.getExe unstable.playwright-mcp;
          ".local/bin/chrome-devtools-mcp".source = lib.getExe local.chrome-devtools-mcp;
          ".local/bin/dbhub".source = lib.getExe local.dbhub;
          ".local/bin/hex".source = hex;
          ".local/bin/hex-apply-settings".source = hexApply;
          ".config/opencode/opencode.json".source = dotfile "opencode-2.0.32/hex-only/.config/opencode/opencode.json";
          ".config/mcp/mcp.json".source = dotfile "mcp/.config/mcp/mcp.json";
          ".omp/agent/mcp.json".source = config.home.file.".config/mcp/mcp.json".source;
          ".t3/userdata/settings.json".source = lib.mkDefault (dotfile "t3code-0.1.6/.t3/userdata/settings.json");
          "${codeUser}/mcp.json".source = dotfile "vscode-1.106.2/.config/Code/User/mcp.json";
          # Bragi uses MCP without the full shared instructions or skill catalog.
          "AGENTS.md".source = lib.mkDefault (dotfile "agents/instructions/code-navigation.md");
          ".codex/AGENTS.md".source = lib.mkDefault config.home.file."AGENTS.md".source;
          ".config/opencode/AGENTS.md".source = lib.mkDefault config.home.file."AGENTS.md".source;
          ".omp/agent/AGENTS.md".source = config.home.file."AGENTS.md".source;
        }
        // lib.optionalAttrs (!darwin) {
          ".local/bin/chromium".source = lib.getExe stable.chromium;
          ".local/bin/mcp-node-repl".source = lib.getExe nodeRepl;
          ".local/bin/wayland-mcp".source = lib.getExe local.wayland-mcp;
        }
        // builtins.listToAttrs (map (package: lib.nameValuePair ".local/bin/${lib.getName package}" {source = lib.getExe package;}) wrappers)
        # Work repositories also use the existing browser launcher names.
        // builtins.listToAttrs (map (name:
          lib.nameValuePair ".local/bin/opencode-mcp-${name}" {
            source = config.home.file.".local/bin/mcp-${name}".source;
          }) ["chrome-devtools" "nixos" "playwright"]);
      activation = {
        codebaseMemory = lib.hm.dag.entryAfter ["writeBoundary"] ''
          run ${codebaseMemory} --configure
        '';
        hexDotfiles = lib.hm.dag.entryAfter (["linkGeneration"] ++ lib.optional (!darwin) "reloadSystemd") ''
          if ! run ${hexApply}; then
            warnEcho "Hex couldn't apply its settings from ${hexConfig}."
          fi
        '';
        hexMcpMeetings = lib.hm.dag.entryAfter ["writeBoundary"] ''
          $DRY_RUN_CMD ${stable.coreutils}/bin/install -d -m 700 ${lib.escapeShellArg hexMeetings}
        '';
        dbhubLocalDatabase =
          lib.hm.dag.entryAfter [
            "writeBoundary"
          ] ''
            $DRY_RUN_CMD ${stable.coreutils}/bin/install -d -m 700 ${lib.escapeShellArg "${config.xdg.dataHome}/dbhub"}
          '';
      };
    };
    xdg.configFile = {
      "dbhub/local.toml".text = ''
        [[sources]]
        id = "local"
        description = "Local SQLite sandbox"
        dsn = "sqlite://${config.xdg.dataHome}/dbhub/local.sqlite"
      '';
      "hex/hex-settings.json".source = config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/hex-3.5.2/.config/hex/hex-settings.json";
      "hex/vocabulary.json".source = config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/hex-3.5.2/.config/hex/vocabulary.json";
    };
  };
}
