{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
}: let
  assets = {
    x86_64-linux = {
      target = "linux_x86_64";
      hash = "sha256-ChMkCnFuLs4Q/9v4QhQ/7ip7n5eOfI1Ls4nn5JW4g2E=";
    };
    aarch64-linux = {
      target = "linux_arm64";
      hash = "sha256-SaX/N71IbZA10AJ8XS2YVlw7ULRFACQLILilpOcK74w=";
    };
    x86_64-darwin = {
      target = "darwin_x86_64";
      hash = "sha256-wLn1mzeAbK/MkXz7BZpWmKpjmTT9JIAiUXFIq28EMso=";
    };
    aarch64-darwin = {
      target = "darwin_arm64";
      hash = "sha256-Alg7XVOcTQB56YBFRGQu3YEOmzl3dNZkcLcz86agMU0=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "Unsupported bitbucket-cli platform: ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "bitbucket-cli";
    version = "0.42.8";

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
