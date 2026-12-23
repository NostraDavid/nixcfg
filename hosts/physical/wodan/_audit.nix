{
  stable,
  unstable,
  lib,
  ...
}: let
  audit = stable.writeShellApplication {
    name = "wodan-audit";
    runtimeInputs = with stable; [coreutils diffutils findutils util-linux nix clamav jq unstable.grype unstable.sbomnix];
    text = builtins.readFile ../../../scripts/wodan-audit.sh;
  };
  jobs = {
    inventory = "hourly";
    integrity = "daily";
    malware = "weekly";
  };
  units = f: lib.mapAttrs' (name: schedule: lib.nameValuePair "wodan-audit-${name}" (f name schedule)) jobs;
in {
  home.packages = [audit];
  systemd.user.services =
    units (name: _: {
      Unit.OnFailure = lib.optionals (name != "inventory") ["wodan-audit-alert@%n.service"];
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe audit} ${name}";
        Nice = 19;
        IOWeight = 10;
        NoNewPrivileges = true;
      };
    })
    // {
      "wodan-audit-alert@" = {
        Service = {
          Type = "oneshot";
          ExecStart = ''${stable.libnotify}/bin/notify-send -u critical "Wodan beveiligingscontrole" "%i vraagt aandacht. Bekijk ~/.local/state/wodan-audit en het gebruikersjournaal."'';
        };
      };
    };
  systemd.user.timers = units (_: schedule: {
    Timer = {
      OnCalendar = schedule;
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
    Install.WantedBy = ["timers.target"];
  });
}
