_: {
  den.aspects.pihole-tls = {
    homeManager = {
      pkgs,
      inputs,
      lib,
      ...
    }: let
      site = lib.importJSON (inputs.workstation-site + "/settings.json");
      ca =
        if site == {}
        then "%h/.config/nixcfg/pihole-ca.crt"
        else "${inputs.workstation-certs}/forgejo-ca.crt";
    in {
      systemd.user.services = {
        pihole-tls-watch = {
          Unit = {
            ConditionPathExists = ca;
            Description = "Check Pi-hole certificate renewal and HTTPS";
            OnFailure = ["pihole-tls-alert.service"];
          };
          Service = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 ${../../scripts/pihole-tls.py} check --ca ${ca}";
            Environment = ["PATH=${pkgs.lib.makeBinPath [pkgs.openssl]}" "NIXCFG_SITE=${inputs.workstation-site}/settings.json"];
          };
        };
        pihole-tls-alert = {
          Unit.Description = "Report a Pi-hole certificate renewal failure";
          Service = {
            Type = "oneshot";
            ExecStart = "${pkgs.libnotify}/bin/notify-send --urgency=critical Pi-hole 'Certificaatvernieuwing of HTTPS-controle mislukt. Controleer Certificaten onder Beheer.'";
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
