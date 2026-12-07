{
  fetchurl,
  lib,
  stdenvNoCC,
}: let
  assets = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-fOsfwbyo1Hrb0scNWaQHIrVULYYd2jAX5zPKolAW8LM=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      hash = "sha256-qssPmY//xT4SdwqjxFJ7blisdnrjTzhK5E7eu+b8E2k=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-X80HZnlNS3kQX7njlvfQpFmuqQ6pYViYtrP4rIN/yvE=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-Id09BVQg/Svl6i+lJmA1ElXk7MoWKI2HTBrdXGFIZ3k=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "dfdu: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dfdu";
    version = "0.6.1";

    src = fetchurl {
      url = "https://github.com/jordond/dfdu/releases/download/v${finalAttrs.version}/dfdu-${asset.target}.tar.xz";
      inherit (asset) hash;
    };

    dontBuild = true;
    # Keep the upstream executable intact, including its macOS code signature.
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 dfdu "$out/bin/dfdu"
      install -Dm644 LICENSE "$out/share/licenses/dfdu/LICENSE"
      runHook postInstall
    '';

    meta = {
      description = "Disk usage analyzer and duplicate file finder";
      homepage = "https://github.com/jordond/dfdu";
      license = lib.licenses.mit;
      mainProgram = "dfdu";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
