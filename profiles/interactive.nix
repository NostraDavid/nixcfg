{den, ...}: {
  den.aspects.interactive = {
    includes = with den.aspects; [
      annotation
      code-navigation
      common-tooling
      mcp
      nix-index
      opencode-desktop
      worktrunk
    ];
  };
}
