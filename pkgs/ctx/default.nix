{
  autoPatchelfHook,
  fetchFromGitHub,
  fetchurl,
  lib,
  stdenvNoCC,
}: let
  binaries = {
    x86_64-linux = {
      asset = "ctx-linux-x64";
      hash = "sha256-z37wbqViqFBHKZI24loVJJ/euD4Lhjq+M4rEsX9/feA=";
    };
    aarch64-darwin = {
      asset = "ctx-macos-arm64";
      hash = "sha256-foLzqSTkqudNMZXuOBPMu+IT0aSLCfT7kjMtgwwRMl0=";
    };
    x86_64-darwin = {
      asset = "ctx-macos-x64";
      hash = "sha256-JtmgZB4d6a++7OyKYpt6WmK6c0dD7ZH8WCmKqFbgyM4=";
    };
  };
  binary = binaries.${stdenvNoCC.hostPlatform.system} or (throw "ctx: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "ctx";
    version = "2.6.0";

    src = fetchurl {
      url = "https://github.com/ctxrs/ctx/releases/download/v${finalAttrs.version}/${binary.asset}";
      inherit (binary) hash;
    };
    skillSource = fetchFromGitHub {
      owner = "ctxrs";
      repo = "ctx";
      tag = "v${finalAttrs.version}";
      hash = "sha256-Ocafm76dgHwIsvihdPiOXtNdp8bQeI4MjzQc1ysKceM=";
    };

    nativeBuildInputs = lib.optionals stdenvNoCC.hostPlatform.isLinux [autoPatchelfHook];
    dontUnpack = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 "$src" "$out/bin/ctx"
      mkdir -p "$out/share/skills"
      cp -r "$skillSource/skills/ctx" "$out/share/skills/ctx"
      runHook postInstall
    '';

    meta = {
      description = "Search local coding-agent history and retrieve original sessions";
      homepage = "https://ctx.rs";
      license = lib.licenses.asl20;
      mainProgram = "ctx";
      platforms = builtins.attrNames binaries;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
