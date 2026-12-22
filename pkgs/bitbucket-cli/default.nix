{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
}: let
  assets = {
    x86_64-linux = {
      target = "linux_x86_64";
      hash = "sha256-Zt0C7pCu16lauIHa1TNGA3QEaRaH4gwJx1nfc3t2yis=";
    };
    aarch64-linux = {
      target = "linux_arm64";
      hash = "sha256-CjbqYjSNye6DSRgLMP1Qaqr2KF7fUbCC3XZW2b129yM=";
    };
    x86_64-darwin = {
      target = "darwin_x86_64";
      hash = "sha256-JM8ZtPxCC2Ybm8i/BB8NAEGtwOv5LZLVVCrQEr2L0l0=";
    };
    aarch64-darwin = {
      target = "darwin_arm64";
      hash = "sha256-x3cx6kaSqj59xHr7fcO3V96Ceu7SyJsG1kfSziVwpo0=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "Unsupported bitbucket-cli platform: ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "bitbucket-cli";
    version = "0.43.1";

    src = fetchurl {
      url = "https://github.com/avivsinai/bitbucket-cli/releases/download/v${finalAttrs.version}/bkt_${finalAttrs.version}_${asset.target}.tar.gz";
      inherit (asset) hash;
    };

    dontUnpack = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir extracted
      tar -xzf "$src" -C extracted
      install -Dm755 extracted/bkt "$out/bin/bkt"
      runHook postInstall
    '';

    doInstallCheck = true;
    nativeInstallCheckInputs = [versionCheckHook];

    meta = {
      description = "Bitbucket CLI for Bitbucket Cloud and Data Center";
      homepage = "https://github.com/avivsinai/bitbucket-cli";
      changelog = "https://github.com/avivsinai/bitbucket-cli/releases/tag/v${finalAttrs.version}";
      license = lib.licenses.mit;
      mainProgram = "bkt";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
