{den, ...}: {
  den.aspects = {
    agent-memory = {
      homeManager = {
        imports = [
          ./_agent-memory.nix
        ];
      };
    };
    mcp = {
      includes = with den.aspects; [
        agent-memory
      ];
      homeManager = {
        imports = [
          ./_home.nix
        ];
      };
      darwin = {inputs, ...}: {
        nix-homebrew.taps."anomalyco/homebrew-tap" = inputs.hex-tap;
        homebrew.casks = [
          {
            name = "anomalyco/tap/hex";
            trusted = true;
          }
        ];
      };
    };
  };
}
