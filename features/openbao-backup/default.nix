_: {
  den.aspects.openbao-backup.homeManager = {
    inputs,
    lib,
    pkgs,
    ...
  }: let
    maintenance = pkgs.writeShellApplication {
      name = "openbao-maintain";
      runtimeInputs = [pkgs.python3 pkgs.age pkgs.openssh];
      text = ''exec env NIXCFG_SITE=${inputs.workstation-site}/settings.json python3 ${../../scripts/openbao-maintain.py} "$@"'';
    };
    service = command: {
      Unit = {
        Description = "OpenBao ${command}";
        OnFailure = ["openbao-alert.service"];
        ConditionPathExists = "%h/.local/state/nixcfg/openbao/enabled";
        Requires = ["sops-nix.service"];
        After = ["sops-nix.service"];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${maintenance}/bin/openbao-maintain ${command}";
        UMask = "0077";
      };
    };
    timer = calendar: {
      Install.WantedBy = ["timers.target"];
      Timer = {
        OnCalendar = calendar;
        Persistent = true;
        RandomizedDelaySec = "3m";
      };
    };
  in {
    imports = [./_secrets.nix];
    home.packages = [maintenance];
    home.file.".local/bin/openbao-maintain".source = "${maintenance}/bin/openbao-maintain";
    systemd.user.services = {
      openbao-backup = service "backup";
      openbao-tls = service "tls";
      openbao-watch = service "check";
      homepage-backup-report = lib.recursiveUpdate (service "report") {
        Unit = {
          Description = "Publish the off-host backup status to Homepage";
          OnFailure = ["homepage-report-alert.service"];
        };
      };
      homepage-report-alert = {
        Unit.Description = "Report a stale Homepage backup status";
        Service = {
          Type = "oneshot";
          ExecStart = "${pkgs.libnotify}/bin/notify-send --urgency=normal Homepage 'De back-upstatus kon niet worden bijgewerkt. Controleer homepage-backup-report.service.'";
        };
      };
      openbao-alert = {
        Unit.Description = "Report OpenBao rotation, health or backup failure";
        Service = {
          Type = "oneshot";
          ExecStart = "${pkgs.libnotify}/bin/notify-send --urgency=critical OpenBao 'Vault maintenance failed. Check the OpenBao user service logs.'";
        };
      };
    };
    systemd.user.timers = {
      openbao-backup = timer "*-*-* *:10:00";
      openbao-tls = timer "*-*-01,15 03:00:00";
      openbao-watch = timer "*:0/5";
      homepage-backup-report = timer "*:0/5";
    };
  };
}
