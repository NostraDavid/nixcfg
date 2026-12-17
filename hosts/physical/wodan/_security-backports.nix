# Short-lived ABI-preserving backports for Wodan's 26.05 generation.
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

  # CVE-2026-135736 and CVE-2026-135743. The 4.4 branch also needs
  # the MOV fix for CVE-2026-40962, already in 7.1.4 and newer.
  filters = [
    (patch "deband" "FFmpeg/FFmpeg" "24ad423d908cd595c983b6c503ddb0ee94901ba2" "sha256-FSIwhp6nTj/Un7vldU4ApS2/1NuzKLs+67nxPCl3Fyg=")
    (patch "dynaudnorm" "FFmpeg/FFmpeg" "3dd257f99b5cdc1bf38e1cadff1e34ec559c7b7c" "sha256-tcqvk15ur9nnVWKELQt0CpQMknDU3ZzbpuogJJxgCr8=")
  ];
  mov = patch "mov" "FFmpeg/FFmpeg" "d6e2a6e7ea4b6906dc9a0cbe32226eb3064525df" "sha256-sh4S5WfePqxzrp5KfZGc5h2LHjJ3AQbRTwsZc88HvQY=";

  # CVE-2026-46470. Upstream paths include subprojects/gst-plugins-good.
  qtdemux = patch "gst" "GStreamer/gstreamer" "dbd4cb49e72836d2372de2d2043d28c7a7fce9c4" "sha256-XIE4JL0bMnPP2dpviitkd2qMnca3fMMsSLGjX/xvLBw=";
  # GLib 2.88 uses dashes in the test names. Keep the upstream regression test.
  introspection = let
    upstream = patch "glib" "GNOME/glib" "c9da977c178fbfc0e4caf99f9fdf5dc433d6fcc2" "sha256-dH6NgpmBmePKiqI4XnWlL6Z30As6XJ+n1K0bK7nlY7o=";
  in
    pkgs.runCommand "CVE-2026-58016.patch" {} ''
      sed 's|/gdbus/introspection/|/gdbus/introspection-|g' ${upstream} > "$out"
    '';
  desktop = p:
    backport p.glib "2.88.3" (append [introspection])
    ++ backport p.gst_all_1.gst-plugins-good "1.26.11" (old: {
      postPatch =
        (old.postPatch or "")
        + ''
          patch -p3 < ${qtdemux}
        '';
    })
    ++ backport p.ffmpeg-headless "8.1.3" (append filters);

  # WebKit pins its own libjxl ABI independently of the default version.
  webkitJxl =
    lib.findSingle (p: p.pname or null == "libjxl") null
    (throw "Review Playwright WebKit's libjxl inputs")
    unstable.playwright-driver.components.webkit.buildInputs;
in {
  nixpkgs.overlays = [
    (_: prev: {
      # 26.05 matches full store names only. Optimised GTK and GStreamer
      # binaries also embed bare hashes, keeping unpatched libraries reachable.
      # The pinned newer helper rewrites those when the package name is unchanged.
      inherit (unstable) replaceDirectDependencies;

      # CVE-2026-149223: libvirt adds this package to virtchd's PATH.
      # Prefer stable again as soon as it ships the QCOW2 fix.
      cloud-hypervisor =
        lib.findFirst
        (package: lib.versionAtLeast package.version "54.2")
        (throw "Wodan requires Cloud Hypervisor >= 54.2 for CVE-2026-149223")
        [prev.cloud-hypervisor unstable.cloud-hypervisor];
    })
  ];

  system.replaceDependencies.replacements =
    desktop pkgs
    ++ desktop pkgs.pkgsi686Linux
    ++ backport pkgs.ffmpeg_4 "4.4.8" (append (filters ++ [mov]))
    ++ backport pkgs.ffmpeg_7 "7.1.5" (append filters)
    ++ backport pkgs.ffmpeg "8.1.3" (append filters)
    ++ backport pkgs.ffmpeg-full "8.1.3" (append filters)
    ++ backport unstable.ffmpeg "9.0.2" (append filters)
    ++ backport unstable.ffmpeg-headless "9.0.2" (append filters)
    ++ backport pkgs.gpsd "3.27.5" (append [
      # CVE-2026-58459, including both prerequisite gpsprof changes.
      (patch "gps1" "ntpsec/gpsd" "5581ba196d826a984fbfaf792b7d58535f9911ce" "sha256-MmqEQ+hEiCpItbOCW8jgRriDiPOJl42Wa6Ob7WoURi4=")
      (patch "gps2" "ntpsec/gpsd" "1a6bb7bcbdf58aa940132e630870af061dc88537" "sha256-JGSDC2OjzWKwi5tmNCU7Rf1BsvMMVXATDjirhV+voHg=")
      (patch "gps3" "ntpsec/gpsd" "4c06658e988f4ced1a7a574ce082a22ef625df56" "sha256-LaprA6NVYyYYYKY/7KjkEyZrbTbcs08/WsBEqciUxs4=")
    ])
    ++ lib.optionals (webkitJxl != null) (backport webkitJxl.out "0.8.2" (append [
      # CVE-2024-11403, upstream's 0.8 branch.
      (patch "jxl" "libjxl/libjxl" "63a9e0942c1c08cc011f3c61810d80d6ae366f3c" "sha256-4IjUidLFZFXYJpS16H+aPxORVJm9/Tfez8MmiakiPW4=")
    ]));
}
