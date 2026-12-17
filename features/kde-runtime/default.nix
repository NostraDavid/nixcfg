_: {
  den.aspects.kde-runtime = {
    nixos.imports = [
      ({
        lib,
        local,
        main-user,
        stable,
        ...
      }: {
        services.displayManager = {
          sddm = {
            enable = true;
            # The greeter runs on X11 independently of the selected Plasma session.
            wayland.enable = false;
            theme = "Win11OS-dark";
            package = lib.mkDefault stable.kdePackages.sddm;
            extraPackages = [
              stable.qt6.qtdeclarative
              stable.qt6.qt5compat
              stable.qt6.qtsvg
            ];
          };
          defaultSession = "plasma";
        };

        environment.systemPackages = [
          local.win11-icon-theme
          local.win11os-kde
        ];

        users.users.${main-user}.packages = [];
      })
    ];
  };
}
