{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  libxkbcommon,
  pipewire,
  gccLib,
  makeWrapper,
  bash,
  sway-unwrapped,
  dbus,
  glib,
}: let
  assets = {
    x86_64-linux = {
      arch = "amd64";
      hash = "sha256-JozRnXt8SN1JsdPNPxCpNYyTAWJTFHkblKiSPb0AMG8=";
    };
    aarch64-linux = {
      arch = "arm64";
      hash = "sha256-V3dKVufFMfxb8ATHo0B1N2jvTJoEn5+I9B3Ip9R0Y20=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system};
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "wayland-mcp";
    version = "0.6.0";
    src = fetchurl {
      url = "https://github.com/alex-oleshkevich/wayland-mcp/releases/download/v${finalAttrs.version}/wayland-mcp-v${finalAttrs.version}-linux-${asset.arch}.tar.gz";
      inherit (asset) hash;
    };

    nativeBuildInputs = [autoPatchelfHook makeWrapper];
    buildInputs = [libxkbcommon pipewire gccLib];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 wayland-mcp "$out/bin/wayland-mcp"
      # Provide a headless desktop for sandbox_start without changing the user session.
      wrapProgram "$out/bin/wayland-mcp" \
        --suffix PATH : "${lib.makeBinPath [sway-unwrapped dbus glib bash]}"
      runHook postInstall
    '';

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      "$out/bin/wayland-mcp" --portal tools --names > tools
      for tool in doctor screenshot click type_text; do
        grep -Fx "$tool" tools
      done
      runHook postInstallCheck
    '';

    meta = {
      description = "MCP server for Wayland desktop capture and input";
      homepage = "https://github.com/alex-oleshkevich/wayland-mcp";
      license = lib.licenses.mit;
      mainProgram = "wayland-mcp";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
