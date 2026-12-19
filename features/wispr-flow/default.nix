{
  den.aspects.wispr-flow = {
    meta.platforms = ["linux"];
    homeManager = {
      lib,
      local,
      osConfig,
      ...
    }: {
      # Only qemu-vm.nix adds the package. Physical hosts also have qemu.firmware.
      home.packages = lib.optional (!(osConfig.virtualisation ? qemu.package)) local.wispr-flow;
    };
  };
}
