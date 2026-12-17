_: {
  den.aspects.kde-runtime = {
    nixos.imports = [
      ({
        config,
        lib,
        local,
        main-user,
        stable,
        ...
      }: let
        inherit (stable.kdePackages) kglobalaccel kwin;
        # KDE bug 524700: decoding a short D-Bus key sequence can abort KWin.
        needsBackport = config.services.desktopManager.plasma6.enable && lib.versionOlder kglobalaccel.version "6.30.0";
        fixedGlobalAccel = kglobalaccel.overrideAttrs (old: {
          patches =
            (old.patches or [])
            ++ [
              (stable.fetchpatch {
                url = "https://github.com/KDE/kglobalaccel/commit/262cc713ac6444498509170749eb4c5ce2f6c7ae.patch";
                hash = "sha256-lxOWHOmGblIuzgE084Uh1Aaq4EDCUVFO1xY0QgexZ88=";
              })
            ];
        });
        # kwin_wayland links KGlobalAccel directly. Reuse the zoom-patched
        # KWin build without recompiling the rest of KDE for this backport.
        fixedKwin = stable.replaceDirectDependencies {
          drv = kwin;
          replacements = [
            {
              oldDependency = kglobalaccel;
              newDependency = fixedGlobalAccel;
            }
          ];
        };
      in {
        security.wrappers.kwin_wayland.source = lib.mkIf needsBackport (lib.mkForce "${fixedKwin}/bin/kwin_wayland");

        # Fail the build if a packaging change leaves KWin loading the old library.
        system.checks = lib.optional needsBackport (
          stable.runCommandLocal "kwin-check-kglobalaccel" {} ''
            ${stable.glibc.bin}/bin/ldd ${fixedKwin}/bin/.kwin_wayland-wrapped > libraries
            grep -F '${fixedGlobalAccel}/lib/libKF6GlobalAccel.so.6' libraries
            touch "$out"
          ''
        );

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
