# Home-manager programs specific to wodan.
{
  config,
  inputs,
  lib,
  local,
  repoRoot,
  stable,
  ...
}: let
  inline = {
    codexDesktopSafe = let
      codexDesktop = inputs.codex-desktop-linux.packages.${stable.stdenv.hostPlatform.system}.codex-desktop;
    in
      stable.symlinkJoin {
        name = "codex-desktop-safe-${codexDesktop.version}";
        paths = [
          codexDesktop
        ];
        nativeBuildInputs = [
          stable.makeWrapper
        ];
        postBuild = ''
          wrapProgram "$out/bin/codex-desktop" \
            --run 'volatile_dir="/tmp/$USER-codex"; ${stable.coreutils}/bin/install -d -m 700 "$volatile_dir"' \
            --set-default CODEX_ELECTRON_DISABLE_GPU_COMPOSITING 1
        '';
      };
  };
in {
  # These applications come from shared workstation profiles. Other hosts keep their selection.
  imports = [
    ./_audit.nix
    {
      options.home.packages = lib.mkOption {
        apply = builtins.filter (p:
          !(builtins.elem (lib.getName p) [
            "blender"
            "endless-sky"
            "godot"
            "itch"
            "jujutsu"
            "k3d"
            "k3s"
            "k9s"
            "libreoffice"
            "nuclear"
            "openrct2"
            "opentofu"
            "pixelorama"
            "podman-compose"
            "podman-desktop"
            "redpanda-rpk"
            "wezterm"
            "xnviewmp"
            "zed-editor"
          ]));
      };
    }
  ];
  nixcfg = {
    codexPluginPackage = local.codex;
    keyboard.winSpaceLayoutSwitch = false;
    plasma.taskbarScreens = [
      0
      1
    ];
  };

  programs = {
    google-chrome = {
      enable = true;
      package = stable.google-chrome;
    };

    plasma = {
      # Always causes brightness flicker on the PG27UCDM desktop. Match the
      # monitor by its EDID name so a different screen can reuse the port.
      startup.startupScript.pg27ucdm-vrr = {
        runAlways = true;
        text = let
          kscreen = "${stable.kdePackages.libkscreen}/bin/kscreen-doctor";
        in ''
          for connector in /sys/class/drm/card*-*; do
            ${stable.gnugrep}/bin/grep -aqs 'PG27UCDM$' "$connector/edid" || continue
            output="''${connector#*-}"
            # KScreen reports Automatic as 2. Avoid reapplying an unchanged layout.
            if ${kscreen} -j | ${lib.getExe stable.jq} -e --arg output "$output" '
              any(.outputs[]; .name == $output and .connected and .enabled and .vrrPolicy != 2)
            ' >/dev/null; then
              ${kscreen} "output.$output.vrrpolicy.automatic"
            fi
          done
        '';
      };

      shortcuts."KDE Keyboard Layout Switcher"."Switch to Next Keyboard Layout" = lib.mkForce [
        "Ctrl+Alt+Space"
        "Meta+Alt+K"
      ];

      kwin.effects.zoom = {
        enable = true;
        mousePointer = "scale";
        mouseTracking = "proportional";
        # Four steps reach exactly 2x linear zoom: one source quarter fills the screen.
        zoomFactor = 1.189207115002721;
      };

      configFile = {
        # KDE's portal reuses saved bindings, including empty ones. Preserve
        # the default keys and action labels shown in System Settings too.
        kglobalshortcutsrc."anomaly.hex" = {
          _k_friendly_name = "Hex";
          dictation-CTRL-LOGO-space = "Meta+Ctrl+Space,Meta+Ctrl+Space,Dictation";
          paste-last-CTRL-ALT-v = "Ctrl+Alt+V,Ctrl+Alt+V,Paste last dictation";
          capture-F9 = "F9,F9,Annotate";
        };

        kcminputrc = {
          "Libinput/1133/49970/Logitech Gaming Mouse G502".PointerAccelerationProfile = 1;
          Mouse = {
            X11LibInputXAccelProfileFlat = true;
            cursorSize = 36;
            cursorTheme = "breeze_cursors";
          };
        };

        ktrashrc."\\/home\\/david\\/.local\\/share\\/Trash" = {
          Days = 7;
          LimitReachedAction = 0;
          Percent = 10;
          UseSizeLimit = true;
          UseTimeLimit = false;
        };

        kwinrc = {
          Desktops = {
            Number = 1;
            Rows = 1;
          };
          NightColor.Active = true;
          TabBox = {
            ActivitiesMode = 0;
            DesktopMode = 0;
            HighlightWindows = false;
            MultiScreenMode = 1;
            OrderMinimizedMode = 1;
          };
          Tiling.padding = 4;
          Xwayland.Scale = 1.25;
          "org.kde.kdecoration2".theme = "__aurorae__svg__WillowDark";
        };
      };
    };

    codexDesktopLinux = {
      enable = true;
      package = inline.codexDesktopSafe;
    };
  };

  xdg = {
    configFile = {
      # Wodan keeps the confirmed input and performance settings separate from the fleet defaults.
      "hex/hex-settings.local.json".source = config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/hex-3.5.2/wodan/.config/hex/hex-settings.local.json";
      "codex-desktop/settings.json".text = builtins.toJSON {
        codex-linux-prompt-window-enabled = false;
        codex-linux-system-tray-enabled = false;
        codex-linux-warm-start-enabled = true;
      };
    };
  };

  home = {
    packages = [
      local.bend
      local.pandacode
      local.playwright-cli
      local.t3code
      stable.eden
    ];
    file =
      lib.genAttrs [
        ".agents/skills/playwright-cli"
        ".codex/skills/playwright-cli"
        ".copilot/skills/playwright-cli"
        ".config/opencode/skills/playwright-cli"
      ] (_: {source = "${local.playwright-cli}/share/skills/playwright-cli";})
      // {
        ".ssh/config".source = config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/openssh/wodan/.ssh/config";
        ".config/wezterm/wezterm.lua".enable = false;
        ".config/herdr/session.json".source = config.lib.file.mkOutOfStoreSymlink "${repoRoot}/dotfiles/herdr-0.9.5/wodan/.config/herdr/session.json";
      };

    activation = {
      downloads = lib.hm.dag.entryAfter ["writeBoundary"] ''
        if ${stable.util-linux}/bin/mountpoint -q "$HOME/data" && [ -d "$HOME/data/Downloads" ]; then
          if [ ! -e "$HOME/Downloads" ] && [ ! -L "$HOME/Downloads" ]; then
            run ln -sT "$HOME/data/Downloads" "$HOME/Downloads"
          fi
          if [ "$HOME/Downloads" -ef "$HOME/data/Downloads" ]; then
            run ${stable.xdg-user-dirs}/bin/xdg-user-dirs-update --set DOWNLOAD "$HOME/data/Downloads"
          fi
        fi
      '';

      codexVolatileLogs =
        lib.hm.dag.entryAfter [
          "writeBoundary"
        ] ''
          codex_dir="$HOME/.codex"
          volatile_dir="/tmp/$USER-codex"

          $DRY_RUN_CMD mkdir -p "$codex_dir" "$volatile_dir"
          $DRY_RUN_CMD chmod 700 "$volatile_dir"

          for name in logs_2.sqlite logs_2.sqlite-shm logs_2.sqlite-wal; do
            link="$codex_dir/$name"
            target="$volatile_dir/$name"

            if [ -L "$link" ] && [ "$(${stable.coreutils}/bin/readlink "$link")" != "$target" ]; then
              $DRY_RUN_CMD rm -f "$link"
            fi

            if [ -e "$link" ] && [ ! -L "$link" ]; then
              $DRY_RUN_CMD rm -f "$link"
            fi

            if [ ! -L "$link" ]; then
              $DRY_RUN_CMD ln -s "$target" "$link"
            fi
          done
        '';
    };
  };

  systemd.user.services.ydotoold = {
    Unit = {
      Description = "ydotool input injection daemon";
    };
    Service = {
      ExecStart = "${stable.ydotool}/bin/ydotoold";
      Restart = "on-failure";
    };
    Install = {
      WantedBy = [
        "default.target"
      ];
    };
  };
}
