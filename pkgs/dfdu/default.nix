{
  fetchurl,
  lib,
  stdenvNoCC,
}: let
  assets = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-usEWRqqMV2w2CdnZ6jDov5x/cKdvLsqjHmF+g29N52Y=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      hash = "sha256-jpe29s3zkQ6R/6In8dbMHEjox2aLvsbis6042fq3EBw=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-dRzqSw/YFF1c+TaVWhPc2zCpO1rGGEOvZCn+Q8x7wnU=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-/vWpjfxwqikePR1M2LHmU3kt1ERe9YzlyspMxQG/SKQ=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "dfdu: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dfdu";
    version = "0.6.4";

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
