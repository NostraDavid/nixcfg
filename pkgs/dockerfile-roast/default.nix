{
  fetchurl,
  lib,
  stdenvNoCC,
  versionCheckHook,
}: let
  assets = {
    x86_64-linux = {
      name = "droast-linux-x86_64";
      hash = "sha256-V6V1ZxhCP+M0bk23qvMkKR5OM2gZovIhBwtJNrARpN4=";
    };
    aarch64-linux = {
      name = "droast-linux-arm64";
      hash = "sha256-zDYLKeQ8sN4EbPoyMLbrtPUjS2Lg0hrMhTiWy12Zkc8=";
    };
    x86_64-darwin = {
      name = "droast-macos-x86_64";
      hash = "sha256-9EjlhhZ5E53dxK8SWzp4i7kXzm9gno+xZV76qOXIUf8=";
    };
    aarch64-darwin = {
      name = "droast-macos-arm64";
      hash = "sha256-xLoXbEk7EHf5oL0TdlbyhMQ9xNJrk54vK356oNvpPn4=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "Unsupported dockerfile-roast platform: ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dockerfile-roast";
    version = "1.10.0";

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
