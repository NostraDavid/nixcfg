{
  fetchurl,
  lib,
  stdenvNoCC,
}: let
  assets = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-W5sIPTuxEOatUi4ywnWAP4zgd/lI64KKfGdIGJPidW0=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      hash = "sha256-xxeJhwmyJ1CjKWq8Q/ODNg4izaTv9h1nYodEFL/qMJE=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-Pz2qiIQ1SdCr3ijcayOp5I1kZKCbiftia6T1Dfi5KzE=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-ch9edNZPzJvsdj67GiRxVJL2+fhe4fX3lSJFEnxz7nI=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "dfdu: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dfdu";
    version = "0.6.3";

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
