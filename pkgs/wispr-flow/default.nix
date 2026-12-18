{
  appimageTools,
  desktop-file-utils,
  fetchurl,
  lib,
}: let
  pname = "wispr-flow";
  version = "1.6.1882";
  src = fetchurl {
    url = "https://dl.wisprflow.com/wispr-flow/linux/x64/WisprFlow-${version}-x64.AppImage";
    hash = "sha256-OLyLtu+K0z7svSy99haXG0Dt2AFnyr6/UfMpw0CvdWM=";
  };
  contents = appimageTools.extractType2 {
    inherit pname version src;
    postExtract = ''
      test -x "$out/resources/rust-native-helper/wispr-flow-helper"
      grep -Fx 'X-AppImage-Version=${version}' "$out/ai.wispr.Flow.desktop"

      # AppRun assumes a private mount and kills processes under its path on
      # exit. A second launch (including a sign-in URL) shares our store path.
      substituteInPlace "$out/AppRun" \
        --replace-fail 'left="$(ours "^$here/" "$here/")"' 'exit "$status"'
    '';
  };
in
  appimageTools.wrapAppImage {
    inherit pname version;
    src = contents;
    passthru = {inherit src;};
    # Shortcuts and restarts must invoke the wrapper, not the unwrapped ELF.
    extraPreBwrapCmds = ''export APPIMAGE="$0"'';
    extraPkgs = pkgs: [
      pkgs.wl-clipboard
      pkgs.wtype
    ];
    nativeBuildInputs = [desktop-file-utils];
    extraInstallCommands = ''
      entry="$out/share/applications/ai.wispr.Flow.desktop"
      install -Dm644 ${contents}/ai.wispr.Flow.desktop "$entry"
      substituteInPlace "$entry" --replace-fail 'Exec=AppRun %u' 'Exec=wispr-flow %u'
      cat >> "$entry" <<'EOF'
      Actions=quit;

      [Desktop Action quit]
      Name=Quit Wispr Flow
      Exec=wispr-flow --quit-app
      EOF
      desktop-file-validate "$entry"
      cp -r ${contents}/usr/share/icons "$out/share/icons"
    '';

    meta = {
      description = "Voice dictation and meeting transcription";
      homepage = "https://wisprflow.ai/";
      license = lib.licenses.unfree;
      platforms = ["x86_64-linux"];
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  }
