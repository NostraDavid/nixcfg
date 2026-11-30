{
  den.aspects.opencode-desktop.homeManager = {stable, ...}: {
    home.packages = [(stable.callPackage ../../pkgs/opencode-v2-desktop {})];
  };
}
