{
  appimageTools,
  fetchurl,
  lib,
  stdenvNoCC,
  undmg,
}: let
  pname = "opencode-desktop";
  version = "2.5.1";
  assets = {
    x86_64-linux = {
      file = "opencode-desktop-linux-x86_64.AppImage";
      hash = "sha256-0ZTNazbMRf2BZ+AAr45EYqOnzjeT47M/2A8VSdwwL8Q=";
    };
    aarch64-darwin = {
      file = "opencode-desktop-mac-arm64.dmg";
      hash = "sha256-oMW3mBobAm2Ci6CWfhavYt94MRxMsc4gzVIG7olyY2w=";
    };
  };
  system = stdenvNoCC.hostPlatform.system;
  asset = assets.${system} or (throw "Unsupported OpenCode Desktop platform: ${system}");
  src = fetchurl {
    url = "https://opencode.ai/files/bin/${version}/${asset.file}";
    inherit (asset) hash;
  };
  contents = appimageTools.extractType2 {
    inherit pname version src;
    postExtract = ''
      test -s "$out/resources/app.asar"
      test -x "$out/resources/opencode-cli"
      grep -Fx '${version}' "$out/resources/opencode-cli.version"

      # The desktop updater is enabled by the presence of this file.
      rm "$out/resources/app-update.yml"

      # Keep the Chromium sandbox even if the AppImage's namespace probe fails.
      substituteInPlace "$out/AppRun" \
        --replace-fail 'NO_SANDBOX=(--no-sandbox)' 'NO_SANDBOX=()'
    '';
  };
  meta = {
    description = "OpenCode v2 desktop client";
    homepage = "https://opencode.ai/v2/docs";
    license = lib.licenses.mit;
    platforms = builtins.attrNames assets;
    sourceProvenance = [lib.sourceTypes.binaryNativeCode];
  };
in
  if stdenvNoCC.hostPlatform.isDarwin
  then
    stdenvNoCC.mkDerivation {
      inherit pname version src meta;
      nativeBuildInputs = [undmg];
      sourceRoot = ".";
      dontBuild = true;
      # The updater configuration and executables are sealed by the app's signature.
      dontFixup = true;
      installPhase = ''
        runHook preInstall
        test -x OpenCode.app/Contents/MacOS/OpenCode
        test -s OpenCode.app/Contents/_CodeSignature/CodeResources
        test -s OpenCode.app/Contents/Resources/app.asar
        test -x OpenCode.app/Contents/Resources/opencode-cli
        grep -Fx '${version}' OpenCode.app/Contents/Resources/opencode-cli.version
        mkdir -p "$out/Applications"
        cp -R OpenCode.app "$out/Applications/"
        runHook postInstall
      '';
    }
  else
    appimageTools.wrapAppImage {
      inherit pname version;
      src = contents;
      passthru = {inherit src;};
      meta = meta // {mainProgram = pname;};
      profile = ''
        export OPENCODE_DISABLE_AUTOUPDATE=true
        export PATH="$PATH:$HOME/.local/bin"

        # Match the terminal client's legacy database preference when starting the service.
        opencode_data_home="''${XDG_DATA_HOME:-$HOME/.local/share}/opencode"
        if [ -z "''${OPENCODE_DB:-}" ] \
          && [ -z "''${NIXPKGS_OPENCODE_DISABLE_LEGACY_DB_WORKAROUND:-}" ] \
          && [ -e "$opencode_data_home/opencode-stable.db" ] \
          && [ ! -e "$opencode_data_home/opencode.db" ]; then
          export OPENCODE_DB="opencode-stable.db"
        fi
      '';
      extraInstallCommands = ''
        install -Dm644 ${contents}/ai.opencode.desktop.desktop \
          "$out/share/applications/ai.opencode.desktop.desktop"
        substituteInPlace "$out/share/applications/ai.opencode.desktop.desktop" \
          --replace-fail 'Exec=AppRun --no-sandbox' 'Exec=opencode-desktop'
        cp -r ${contents}/usr/share/icons "$out/share/icons"
      '';
    }
