{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "lean-verify";
  version = "1.1.0";

  src = fetchFromGitHub {
    owner = "hirosassa";
    repo = "lean-verify";
    rev = "36f077613b91593a5558240e5afe455f36459f9d";
    hash = "sha256-VkOeqeprjtx4PedbINGpP8Pg7lknL2ADfXQcbRU8WPw=";
  };
  patches = [./managed-setup.patch];
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    cd skills/lean-verify
    dest="$out/lean-verify"
    mkdir -p "$dest/references"
    cp SKILL.md ../../LICENSE "$dest/"
    cp -R assets "$dest/"
    cp references/{bug-hunting,perf-equivalence,tactics}.md "$dest/references/"
    cp ${./setup.md} "$dest/references/setup.md"
    runHook postInstall
  '';
  passthru = {
    skillNames = ["lean-verify"];
    updateSkipReason = "Review upstream agent instructions before updating.";
  };
  meta = {
    description = "Agent skill for small Lean 4 correctness and equivalence proofs";
    homepage = "https://github.com/hirosassa/lean-verify";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
  };
}
