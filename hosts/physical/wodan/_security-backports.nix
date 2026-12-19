# Short-lived ABI-preserving backports for Wodan's 26.11 generation.
# Override only the affected runtime outputs to keep cached reverse dependencies.
# Remove each entry when the corresponding pin includes the upstream fix.
{
  pkgs,
  unstable,
  lib,
  ...
}: let
  patch = name: repo: rev: hash:
    pkgs.fetchurl {
      name = "${name}.patch";
      url = "https://github.com/${repo}/commit/${rev}.patch";
      inherit hash;
    };

  # Preserve the output name and length required by system.replaceDependencies.
  backport = package: version: changes:
    lib.optional (package.version == version) {
      oldDependency = lib.getLib package;
      newDependency = lib.getLib (package.overrideAttrs changes);
    };
  append = patches: old: {patches = (old.patches or []) ++ patches;};

  # CVE-2026-135736 and CVE-2026-135743.
  filters = [
    (patch "deband" "FFmpeg/FFmpeg" "24ad423d908cd595c983b6c503ddb0ee94901ba2" "sha256-FSIwhp6nTj/Un7vldU4ApS2/1NuzKLs+67nxPCl3Fyg=")
    (patch "dynaudnorm" "FFmpeg/FFmpeg" "3dd257f99b5cdc1bf38e1cadff1e34ec559c7b7c" "sha256-tcqvk15ur9nnVWKELQt0CpQMknDU3ZzbpuogJJxgCr8=")
  ];

  # WebKit pins its own libjxl ABI independently of the default version.
  webkitJxl =
    lib.findSingle (p: p.pname or null == "libjxl") null
    (throw "Review Playwright WebKit's libjxl inputs")
    unstable.playwright-driver.components.webkit.buildInputs;
in {
  system.replaceDependencies.replacements =
    # Spotify, libvlc and OpenCV still use earlier FFmpeg ABIs.
    backport pkgs.ffmpeg_7-headless "7.1.5" (append filters)
    ++ backport pkgs.ffmpeg_8 "8.1.3" (append filters)
    ++ backport pkgs.ffmpeg_8-headless "8.1.3" (append filters)
    # The stable and unstable pins can share the same FFmpeg outputs.
    ++ lib.concatMap (pkg: backport pkg "9.0.2" (append filters)) (lib.unique [
      pkgs.ffmpeg
      pkgs.ffmpeg-full
      pkgs.ffmpeg-headless
      pkgs.pkgsi686Linux.ffmpeg-headless
      unstable.ffmpeg
      unstable.ffmpeg-headless
    ])
    ++ lib.optionals (webkitJxl != null) (backport webkitJxl.out "0.8.2" (append [
      # CVE-2024-11403, upstream's 0.8 branch.
      (patch "jxl" "libjxl/libjxl" "63a9e0942c1c08cc011f3c61810d80d6ae366f3c" "sha256-4IjUidLFZFXYJpS16H+aPxORVJm9/Tfez8MmiakiPW4=")
    ]));
}
