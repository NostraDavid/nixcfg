{unstable, ...}: {
  # The upstream binary requires GLIBC_2.43. NixOS 26.05 ships 2.42.
  inherit (unstable) stdenvNoCC autoPatchelfHook libxkbcommon pipewire;
  gccLib = unstable.stdenv.cc.cc.lib;
}
