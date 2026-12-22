{
  unstable,
  stable,
  ...
}: {
  home.packages = [
    stable.fsearch # Everything-like file search tool
    stable.geeqie # Image viewer
    stable.gparted # Partition editor
    stable.gramps # Genealogy application
    stable.hardinfo2 # System profiler and benchmark
    stable.kdePackages.kclock # Stopwatch and clock
    stable.keepassxc # Password manager
    stable.meld # Graphical file and directory comparison
    stable.nextcloud-client # Desktop file synchronization
    stable.nomacs # Image viewer
    stable.speedcrunch # calculator
    unstable.synology-drive-client # Synology Drive client
    stable.wireguard-tools # self-hosted VPN
  ];

  xdg.configFile."autostart/synology-drive-autostart.desktop".source = "${unstable.synology-drive-client}/opt/Synology/SynologyDrive/synology-drive-autostart";
}
