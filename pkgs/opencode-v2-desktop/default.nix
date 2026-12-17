{
  _7zz,
  appimageTools,
  fetchurl,
  lib,
  python3,
  stdenv,
  stdenvNoCC,
  undmg,
}: let
  pname = "opencode-desktop";
  version = "2.6.0";
  # 2.6 replaced Electron with Rune. Explicit older pins still use Electron.
  rune = lib.versionAtLeast version "2.6.0";
  assets = {
    x86_64-linux = {
      file = "opencode-desktop-linux-x86_64.AppImage";
      hash = "sha256-sYj/X5fkUtOJu7nt/V1+RCC1SoMaUMwEoFaiDRJLLi0=";
    };
    aarch64-darwin = {
      file = "opencode-desktop-mac-arm64.dmg";
      hash = "sha256-TLoc6EZB4RnT7BbEThVBLK8KhtZTDKEok6vF6vbfaPk=";
    };
  };
  system = stdenvNoCC.hostPlatform.system;
  asset = assets.${system} or (throw "Unsupported OpenCode Desktop platform: ${system}");
  src = fetchurl {
    url = "https://opencode.ai/files/bin/${version}/${asset.file}";
    inherit (asset) hash;
  };
  resources =
    if rune
    then "usr/share/opencode"
    else "resources";
  desktopCommand =
    if rune
    then "opencode"
    else "AppRun --no-sandbox";
  contents = appimageTools.extractType2 {
    inherit pname version src;
    postExtract =
      ''
        test -x "$out/${resources}/opencode-cli"
        grep -Fx '${version}' "$out/${resources}/opencode-cli.version"
      ''
      + (
        if rune
        then ''
          test -x "$out/AppRun"
          test "$out/AppRun" -ef "$out/usr/bin/opencode"
          ${lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
            # The AppImage uses the FHS loader, which is not in the build sandbox.
            export HOME="$TMPDIR" OPENCODE_DISABLE_AUTOUPDATE=true
            ${stdenv.cc.bintools.dynamicLinker} "$out/AppRun" --version | grep -Fx 'opencode-rune ${version} (stable)'
          ''}
        ''
        else ''
          test -s "$out/resources/app.asar"
          rm "$out/resources/app-update.yml"

          # Keep the Chromium sandbox even if the AppImage's namespace probe fails.
          substituteInPlace "$out/AppRun" \
            --replace-fail 'NO_SANDBOX=(--no-sandbox)' 'NO_SANDBOX=()'
        ''
      );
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
      # The Rune DMG contains APFS; undmg only supports HFS.
      nativeBuildInputs =
        if rune
        then [_7zz python3]
        else [undmg];
      unpackCmd = lib.optionalString rune ''7zz x -bd "$curSrc" OpenCode.app'';
      sourceRoot = ".";
      dontBuild = true;
      # The updater configuration and executables are sealed by the app's signature.
      dontFixup = true;
      installPhase = ''
        runHook preInstall
        test -x OpenCode.app/Contents/MacOS/OpenCode
        test -s OpenCode.app/Contents/_CodeSignature/CodeResources
        ${
          if rune
          then ''
            python3 -c 'import plistlib, sys; print(plistlib.load(sys.stdin.buffer)["CFBundleShortVersionString"])' \
              < OpenCode.app/Contents/Info.plist | grep -Fx '${version}'
          ''
          else ''
            test -s OpenCode.app/Contents/Resources/app.asar
          ''
        }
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
        entry="$out/share/applications/ai.opencode.desktop.desktop"
        install -Dm644 ${contents}/ai.opencode.desktop.desktop "$entry"
        # Route opencode:// links to the desktop wrapper, not the terminal CLI.
        substituteInPlace "$entry" --replace-fail 'Exec=${desktopCommand} ' 'Exec=opencode-desktop '
        grep -Ex 'Exec=opencode-desktop %[uU]' "$entry"
        cp -r ${contents}/usr/share/icons "$out/share/icons"
      '';
    }
