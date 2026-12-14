{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
}: let
  assets = {
    x86_64-linux = {
      target = "linux_x86_64";
      hash = "sha256-rkR2NalTzkBPu1HY1hWskVtpjFeGvTG9FSapIoJZivA=";
    };
    aarch64-linux = {
      target = "linux_arm64";
      hash = "sha256-Ne+W2F6iswvuyoU8wWKtvstTF7/zqSxYeo9fWl5Q1Cs=";
    };
    x86_64-darwin = {
      target = "darwin_x86_64";
      hash = "sha256-gKsFp5LcSkAopvjwG2rN501WBxEBNH8FnXH2pK+nOjQ=";
    };
    aarch64-darwin = {
      target = "darwin_arm64";
      hash = "sha256-sx4iYs1KrW+hiYcjfaqAy4dNi9Nku4kT8wxdB03PbtE=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "Unsupported bitbucket-cli platform: ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "bitbucket-cli";
    version = "0.42.6";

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
