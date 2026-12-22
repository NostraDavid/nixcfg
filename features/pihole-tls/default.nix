_: {
  den.aspects.pihole-tls = {
    homeManager = {pkgs, ...}: {
      systemd.user.services = {
        pihole-tls-watch = {
          Unit = {
            ConditionPathExists = "%h/.config/nixcfg/pihole-ca.crt";
            Description = "Check Pi-hole certificate renewal and HTTPS";
            OnFailure = ["pihole-tls-alert.service"];
          };
          Service = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 ${../../scripts/pihole-tls.py} check --ca %h/.config/nixcfg/pihole-ca.crt";
            Environment = "PATH=${pkgs.lib.makeBinPath [pkgs.openssl]}";
          };
        };
        pihole-tls-alert = {
          Unit.Description = "Report a Pi-hole certificate renewal failure";
          Service = {
            Type = "oneshot";
            ExecStart = "${pkgs.libnotify}/bin/notify-send --urgency=critical Pi-hole 'Certificaatvernieuwing of HTTPS-controle mislukt. Controleer Certificaten onder Beheer op home.example.invalid.'";
          };
        };
      };
      systemd.user.timers.pihole-tls-watch = {
        Install.WantedBy = ["timers.target"];
        Timer = {
          OnCalendar = "*:0/15";
          Persistent = true;
          RandomizedDelaySec = "1min";
        };
      };
    };
  };
}
