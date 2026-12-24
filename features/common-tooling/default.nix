_: {
  den.aspects.common-tooling = {
    homeManager = {
      config,
      stable,
      lib,
      local,
      repoRoot,
      unstable,
      ...
    }: let
      asdSte100 = stable.callPackage ../../pkgs/asd-ste100-skill {};
      personal = (config.home.username or null) == "david";
      # macOS already shares its launchd agent between terminals and GUI apps.
      manageAgent = stable.stdenv.hostPlatform.isLinux && personal;
      sshCommands = lib.genAttrs [".local/bin/ssh-unlock" ".local/bin/ssh-lock"] (_: {
        source = config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/ndtk/.local/bin/ssh-key-session";
      });
    in {
      services.ssh-agent = lib.mkIf manageAgent {
        enable = true;
        defaultMaximumIdentityLifetime = 3600;
      };
      systemd.user.sessionVariables = lib.mkIf manageAgent {
        SSH_AUTH_SOCK = "$XDG_RUNTIME_DIR/${config.services.ssh-agent.socket}";
      };
      home = {
        activation = {
          linkPackageCommands = lib.hm.dag.entryAfter ["installPackages" "linkGeneration"] ''
            $DRY_RUN_CMD ${stable.bash}/bin/bash ${./link-package-commands.sh} \
              ${lib.escapeShellArg config.home.profileDirectory} \
              ${lib.escapeShellArg "${config.home.homeDirectory}/.local/bin"}
          '';
        };
        file =
          lib.genAttrs [
            ".agents/skills/asd-ste100"
            ".claude/skills/asd-ste100"
            ".codex/skills/asd-ste100"
            ".config/opencode/skills/asd-ste100"
            ".copilot/skills/asd-ste100"
          ] (_: {source = "${asdSte100}/asd-ste100";})
          // lib.optionalAttrs personal sshCommands;
        packages =
          [
            unstable.actionlint # Check GitHub Actions workflows
            unstable.flameshot # Capture and annotate screenshots
            unstable.fast-resume # Find and resume coding agent sessions
            unstable.herdr # Manage coding agents in a terminal
            local.herdr-app # Official Herdr desktop client
            local.herdr-core # Backend for the official Herdr client
            unstable.omp # Oh My Pi coding agent
            unstable.hurl # Run and test HTTP requests
            unstable.just # Run project commands from a justfile
            unstable.just-lsp # Language server for justfiles
            unstable.lazyjournal # Browse system, file, and container logs
            unstable.less # Page through terminal output
            unstable.lnav # Browse and analyze logs
            unstable.mise # Manage development tools and environments
            unstable.more # Page through terminal output
            unstable.most # Page through terminal output with color and multiple windows
            local.nagini # Verify Python programs with the Viper backend
            unstable.nix-index # Find packages that provide files
            unstable.nix-tree # Explore Nix dependency trees
            unstable.nvd # Compare Nix package versions between generations
            unstable.ov # Page through text with search and table navigation
            local.polars-cli # Run SQL over data files with the Polars engine
            unstable.posting # Send HTTP requests from a terminal interface
            unstable.shfmt # Format shell scripts
            unstable.sqruff # Lint and format SQL
            local.supergif # Convert videos to animated GIFs
            unstable.watchexec # Run commands when files change
            unstable.yazi # Browse files in a terminal
            unstable.zellij # Manage terminal panes and sessions
            unstable.bat-extras.batman # Read man pages with bat syntax highlighting
            local.espeak-ng # Convert text to speech
            (stable.piper-tts.override {
              # Convert text to speech with neural voices
              withAlignment = false;
              withHTTP = false;
              withTrain = false;
            })
          ]
          # Work accounts use distinct Home Manager usernames.
          ++ lib.optionals personal [
            local.cv4pve-cli # Manage Proxmox VE without SSH
            unstable.forgejo-cli
            unstable.git-credential-oauth # Browser login for NDTK Forgejo discovery
          ];
      };
    };
  };
}
