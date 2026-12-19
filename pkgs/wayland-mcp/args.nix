{unstable, ...}: {
  # Keep the GLIBC_2.43 binary and its runtime dependencies on one package set.
  inherit (unstable) stdenvNoCC autoPatchelfHook libxkbcommon pipewire;
  gccLib = unstable.stdenv.cc.cc.lib;
}
