{
  fetchurl,
  lib,
  stdenvNoCC,
  versionCheckHook,
}: let
  assets = {
    x86_64-linux = {
      name = "droast-linux-x86_64";
      hash = "sha256-C8daEdGyam/NaEhUazkO8q4w76Se5HowcCwn2lKb0TA=";
    };
    aarch64-linux = {
      name = "droast-linux-arm64";
      hash = "sha256-P69mlfX585IykLmP8RSrDxrSdOWOoxNt3llFHMFZvkE=";
    };
    x86_64-darwin = {
      name = "droast-macos-x86_64";
      hash = "sha256-hv7lns88Uc1LM+Jl3dJXiMSr+tL/wQJUxlr9RxHTLYU=";
    };
    aarch64-darwin = {
      name = "droast-macos-arm64";
      hash = "sha256-y7r1OTJoQMqxIN6CkfBSjDbHKaFTJcmEAarrYvwmKl0=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "Unsupported dockerfile-roast platform: ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dockerfile-roast";
    version = "1.9.0";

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
