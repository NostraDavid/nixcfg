{
  fetchurl,
  lib,
  stdenvNoCC,
}: let
  assets = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-hkGs27yRuub25gv/9aF+PcxGbDHjC9KQbtwSj5rNWck=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      hash = "sha256-4gNGXfiy7/Tbwu9JdXyI1NsZWXP65w3WLTe/oRlC3S4=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-QWAIVVQSvOFbSMLRtfilfKyiQD0AUJbjujvUrsxLk1M=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-ZbASHg4V7uoSru8r6Xqh754NR4Lay4mY+gk2YeysGDE=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "dfdu: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dfdu";
    version = "0.6.0";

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
