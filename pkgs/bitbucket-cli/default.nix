{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
}: let
  assets = {
    x86_64-linux = {
      target = "linux_x86_64";
      hash = "sha256-oJUGf95qhX8qIceTF5sf1Atrt0wJD50+st9O9odWAsk=";
    };
    aarch64-linux = {
      target = "linux_arm64";
      hash = "sha256-L166+vSfWaNvbyvHOE2BjMBjtqdU3ETdCmuq7TdNPeE=";
    };
    x86_64-darwin = {
      target = "darwin_x86_64";
      hash = "sha256-CR7Tw0lll9BmUjKQ9vUwJKzoaG022jvflPvtyPNCfWQ=";
    };
    aarch64-darwin = {
      target = "darwin_arm64";
      hash = "sha256-UmeXjcksQ50keGhtLoAowNhCDfpLxxSZYq1CGK4Z72w=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system} or (throw "Unsupported bitbucket-cli platform: ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "bitbucket-cli";
    version = "0.41.1";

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
