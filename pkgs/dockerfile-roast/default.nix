{
  fetchurl,
  lib,
  stdenvNoCC,
  versionCheckHook,
}: let
  assets = {
    x86_64-linux = {
      name = "droast-linux-x86_64";
      hash = "sha256-LslfGyltKPxNbw4XFD7OzFH0Yi/nL6f2t039GsWkNeE=";
    };
    aarch64-linux = {
      name = "droast-linux-arm64";
      hash = "sha256-sWgRx2aJR9QioCXW8iVTjy2HDQG0JIDvyKnfO+PF+a8=";
    };
    x86_64-darwin = {
      name = "droast-macos-x86_64";
      hash = "sha256-ZjDeayxMT50m3+5/mOi8vnASkBisAObCf6/r7n0H1Y8=";
    };
    aarch64-darwin = {
      name = "droast-macos-arm64";
      hash = "sha256-q98SXNW4BraMazVzZlTGIfx2bX+eLvwgRK4FjH6ge4s=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "Unsupported dockerfile-roast platform: ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dockerfile-roast";
    version = "1.8.0";

    src = fetchurl {
      url = "https://github.com/immanuwell/dockerfile-roast/releases/download/${finalAttrs.version}/${asset.name}";
      inherit (asset) hash;
    };

    dontUnpack = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 "$src" "$out/bin/droast"
      runHook postInstall
    '';

    doInstallCheck = true;
    nativeInstallCheckInputs = [versionCheckHook];

    meta = {
      description = "Opinionated Dockerfile linter";
      homepage = "https://github.com/immanuwell/dockerfile-roast";
      changelog = "https://github.com/immanuwell/dockerfile-roast/releases/tag/${finalAttrs.version}";
      license = lib.licenses.mit;
      mainProgram = "droast";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
