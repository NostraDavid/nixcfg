{
  appimageTools,
  fetchurl,
  lib,
  stdenvNoCC,
  unzip,
}: let
  pname = "t3code";
  version = "0.1.17";
  linuxHash = "sha256-lbiapjqzGdylyBeXUNB9I7j7we4NUGkQHnpAmX6SacQ=";
  darwinHash = "sha256-LPFZniLJSPjBp1yzd2+7a58IxkirYoA8uhr8blA+gLE=";
  linuxAsset =
    if lib.versionOlder version "0.1.10"
    then "T3-Code-${version}-x86_64.AppImage"
    else "T3-Code-x86_64.AppImage";
  src = fetchurl (
    if stdenvNoCC.hostPlatform.isDarwin
    then {
      url = "https://github.com/pingdotgg/t3code/releases/download/v${version}/T3-Code-${version}-arm64.zip";
      hash = darwinHash;
    }
    else {
      url = "https://github.com/pingdotgg/t3code/releases/download/v${version}/${linuxAsset}";
      hash = linuxHash;
    }
  );
  meta = {
    description = "T3 Code desktop interface for coding agents";
    homepage = "https://t3.codes";
    changelog = "https://github.com/pingdotgg/t3code/releases/tag/v${version}";
    license = lib.licenses.mit;
    mainProgram = pname;
    platforms = ["x86_64-linux" "aarch64-darwin"];
    sourceProvenance = [lib.sourceTypes.binaryNativeCode];
  };
in
  if stdenvNoCC.hostPlatform.isDarwin
  then
    stdenvNoCC.mkDerivation {
      inherit pname version src meta;
      nativeBuildInputs = [unzip];
      dontUnpack = true;
      dontFixup = true;
      installPhase = ''
        runHook preInstall
        mkdir -p "$out/Applications" "$out/bin"
        unzip -q "$src" -d "$out/Applications"
        test -x "$out/Applications/T3 Code (Beta).app/Contents/MacOS/T3 Code (Beta)"
        ln -s "$out/Applications/T3 Code (Beta).app/Contents/MacOS/T3 Code (Beta)" "$out/bin/t3code"
        runHook postInstall
      '';
    }
  else let
    contents = appimageTools.extract {inherit pname version src;};
  in
    appimageTools.wrapType2 {
      inherit pname version src meta;

      # T3's Node backend needs the host trust bundle for private forges.
      # The FHS wrapper mounts the host's /etc/ssl at the same path.
      extraPreBwrapCmds = ''
        if [[ -r /etc/ssl/certs/ca-certificates.crt ]]; then
          export NODE_EXTRA_CA_CERTS="''${NODE_EXTRA_CA_CERTS:-/etc/ssl/certs/ca-certificates.crt}"
        fi
      '';

      extraInstallCommands = ''
        install -Dm644 ${contents}/t3code.desktop "$out/share/applications/t3code.desktop"
        substituteInPlace "$out/share/applications/t3code.desktop" \
          --replace-fail 'Exec=AppRun' 'Exec=t3code'
        cp -r ${contents}/usr/share/icons "$out/share/icons"
      '';
    }
