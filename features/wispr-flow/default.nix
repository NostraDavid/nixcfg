{
  den.aspects.wispr-flow = {
    meta.platforms = ["linux"];
    homeManager = {
      lib,
      local,
      osConfig,
      ...
    }: {
      # Both NixOS build-vm variants inherit the host and import qemu-vm.nix.
      home.packages = lib.optional (!(osConfig.virtualisation ? qemu)) local.wispr-flow;
    };
  };
}
