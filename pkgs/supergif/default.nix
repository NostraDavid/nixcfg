{
  lib,
  rustPlatform,
  fetchFromGitHub,
  python3,
  ffmpeg,
}:
rustPlatform.buildRustPackage {
  pname = "supergif";
  version = "0-unstable-2026-12-18";

  # Upstream has no tagged releases or prebuilt encoder.
  src = fetchFromGitHub {
    owner = "jordanful";
    repo = "supergif";
    rev = "31dacd9e7d06c1c2782381bd546f999ddae2fc10";
    hash = "sha256-VrEBmfQ9bAbEgGmKMY0Jx1HLVcpVRxm6vOKZC0XVkQo=";
  };
  cargoHash = "sha256-tSVAZXWFBEqTNpGtokXtEFYGawD3qdKlSOr2UYRAFho=";

  buildInputs = [python3];

  # The public CLI decodes video before invoking the raw RGB encoder.
  postInstall = ''
    mkdir -p "$out/libexec"
    mv "$out/bin/supergif" "$out/libexec/supergif"
    install -m755 supergif "$out/bin/supergif"
    substituteInPlace "$out/bin/supergif" \
      --replace-fail 'target/release/supergif' '../libexec/supergif' \
      --replace-fail '"ffmpeg"' '"${lib.getExe ffmpeg}"' \
      --replace-fail '"ffprobe"' '"${lib.getExe' ffmpeg "ffprobe"}"'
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

  passthru.updateSkipReason = "Upstream has no tagged releases yet.";

  meta = {
    description = "Convert videos to animated GIFs using a rate-distortion optimized encoder";
    homepage = "https://github.com/jordanful/supergif";
    license = lib.licenses.unfree; # Upstream does not specify a code license.
    mainProgram = "supergif";
    platforms = lib.platforms.unix;
  };
}
