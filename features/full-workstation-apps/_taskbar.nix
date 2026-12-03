{
  config,
  lib,
  ...
}: let
  taskbarLaunchers =
    [
      "preferred://filemanager"
      "applications:firefox-esr.desktop"
      "applications:code.desktop"
      "applications:com.mitchellh.ghostty.desktop" # generic terminal
      "applications:t3code.desktop"
      "applications:kitty.desktop"
      "applications:chatgpt.desktop"
    ]
    ++ lib.optional config.programs.google-chrome.enable "applications:google-chrome.desktop"
    ++ [
      "applications:chromium-browser.desktop"
      "applications:io.missioncenter.MissionCenter.desktop"
      "applications:org.keepassxc.KeePassXC.desktop"
      "applications:steam.desktop"
      "applications:signal.desktop"
      "applications:legcord.desktop"
      "applications:whatpulse.desktop"
      "applications:spotify.desktop"
      "applications:org.gnome.Evolution.desktop"
      "applications:io.github.cboxdoerfer.FSearch.desktop"
      "applications:Alacritty.desktop"
    ]
    ++ config.nixcfg.plasma.extraTaskbarLaunchers;
  mkBottomPanel = screen: {
    inherit screen;
    location = "bottom";
    widgets = [
      "org.kde.plasma.kickoff"
      "org.kde.plasma.pager"
      {
        iconTasks.launchers = taskbarLaunchers;
      }
      "org.kde.plasma.marginsseparator"
      {
        systemTray = {
          items.extra = [
            "org.kde.plasma.cameraindicator"
            "org.kde.plasma.clipboard"
            "org.kde.plasma.manage-inputmethod"
            "org.kde.plasma.keyboardlayout"
            "org.kde.plasma.devicenotifier"
            "org.kde.plasma.notifications"
            "org.kde.plasma.mediacontroller"
            "org.kde.plasma.brightness"
            "org.kde.plasma.networkmanagement"
            "org.kde.kscreen"
            "org.kde.plasma.keyboardindicator"
            "org.kde.plasma.battery"
            "org.kde.plasma.weather"
            "org.kde.plasma.volume"
          ];
        };
      }
      {
        digitalClock = {
          date = {
            enable = true;
            format = "isoDate";
          };
          time = {
            format = "24h";
            showSeconds = "never";
          };
        };
      }
      "org.kde.plasma.showdesktop"
    ];
  };
in {
  options.nixcfg.plasma.taskbarScreens = lib.mkOption {
    type = lib.types.listOf lib.types.ints.unsigned;
    default = [
      0
    ];
    description = "Screen indices that receive the full-workstation Plasma taskbar.";
  };

  options.nixcfg.plasma.extraTaskbarLaunchers = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [];
    description = "Host-specific application launchers added after the shared coding tools.";
  };

  config = {
    programs.plasma.panels =
      map mkBottomPanel config.nixcfg.plasma.taskbarScreens;
  };
}
