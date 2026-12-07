{
  lib,
  linkFarm,
  src,
}: let
  skillNames = builtins.attrNames (lib.filterAttrs (_: enabled: enabled) (import ./skills.nix));
  entries = map (name: let
    path = "${src}/skills/${name}";
  in
    assert lib.assertMsg (builtins.pathExists "${path}/SKILL.md") "Missing polars-skills skill: ${name}"; {
      inherit name path;
    })
  skillNames;
in
  (linkFarm "polars-skills" entries).overrideAttrs (_: {
    version = "0.4.1";
    passthru = {inherit skillNames;};
    meta.license = lib.licenses.mit;
  })
