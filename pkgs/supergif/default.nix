{
  fetchurl,
  ffmpeg,
  lib,
  makeWrapper,
  python3,
  stdenvNoCC,
}: let
  assets = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-4pIJn6h9aGhIudWSxa8bfUdRVnXXrShqgG6/uXycPwk=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      hash = "sha256-qHJKvOGQ8OiyuaFmiUwxDj195fpYGQwvwcc1X34Oo3s=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-7HBInia+WVylFut3cJiAFwQA6LF8y6XHhdT4mqtTq/o=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-v4mJ4QZZ76XZmLZx7CKdWnF56gZOlLLqo5hOWa2zpvk=";
    };
  };
  system = stdenvNoCC.hostPlatform.system;
  asset = assets.${system} or (throw "supergif: unsupported system ${system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "supergif";
    version = "0.1.2";

    src = fetchurl {
      url = "https://github.com/jordanful/supergif/releases/download/v${finalAttrs.version}/supergif-v${finalAttrs.version}-${asset.target}.tar.gz";
      inherit (asset) hash;
    };

    nativeBuildInputs = [makeWrapper];
    sourceRoot = "supergif-v${finalAttrs.version}-${asset.target}";
    dontBuild = true;
    # Keep the prebuilt encoder bytes intact.
    dontFixup = true;

    # The release CLI is a Python script that resolves the encoder next to itself.
    installPhase = ''
      runHook preInstall
      install -Dm755 supergif "$out/libexec/supergif/supergif"
      install -Dm755 supergif-encoder "$out/libexec/supergif/supergif-encoder"
      makeWrapper ${python3}/bin/python3 "$out/bin/supergif" \
        --add-flags "$out/libexec/supergif/supergif" \
        --prefix PATH : ${lib.makeBinPath [ffmpeg]}
      runHook postInstall
    '';

    doInstallCheck = true;
    nativeInstallCheckInputs = [ffmpeg];
    installCheckPhase = ''
      runHook preInstallCheck
      ffmpeg -v error -f lavfi -i testsrc=size=64x48:rate=5 -frames:v 3 -c:v ffv1 input.mkv
      "$out/bin/supergif" --width 32 input.mkv output.gif
      ffprobe -v error -show_entries stream=codec_name,width,height,nb_frames \
        -of csv=p=0 output.gif | grep -Fx 'gif,32,24,3'
      runHook postInstallCheck
    '';

    meta = {
      description = "Convert videos to animated GIFs using a rate-distortion optimized encoder";
      homepage = "https://github.com/jordanful/supergif";
      changelog = "https://github.com/jordanful/supergif/releases/tag/v${finalAttrs.version}";
      license = lib.licenses.unfree; # Upstream does not specify a code license.
      mainProgram = "supergif";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
