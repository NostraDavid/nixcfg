{
  fetchFromGitHub,
  lib,
  python3,
  stdenvNoCC,
}: let
  # Keep separately reviewed installation and credential workflows out of the bundle.
  names = [
    "academy-guide"
    "algorithmic-art"
    "brand-guidelines"
    "canvas-design"
    "discernment-nudge"
    "docx"
    "frontend-design"
    "internal-comms"
    "pdf"
    "pptx"
    "slack-gif-creator"
    "theme-factory"
    "webapp-testing"
    "xlsx"
  ];
in
  stdenvNoCC.mkDerivation {
    pname = "anthropic-skills";
    version = "0-unstable-2026-12-04";
    src = fetchFromGitHub {
      owner = "anthropics";
      repo = "skills";
      rev = "c82f95bc9d46711013adb11f692bcd915f559ce0";
      hash = "sha256-nRGOpLtU+chTbXIm5j9nKTLWFhGz4I16NF3f0GAZibU=";
    };

    nativeBuildInputs = [python3];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      for name in ${lib.escapeShellArgs names}; do
        dest="$out/anthropic-$name"
        test -f "skills/$name/LICENSE.txt"
        cp -R "skills/$name" "$dest"
        cp THIRD_PARTY_NOTICES.md "$dest/"
        python ${../adapt-imported-skill.py} "$dest/SKILL.md" "$name" anthropic
      done
      runHook postInstall
    '';

    passthru = {
      skillNames = map (name: "anthropic-${name}") names;
      updateSkipReason = "Review upstream agent instructions, scripts, and licenses before updating.";
    };

    meta = {
      description = "Explicit-use selection of Anthropic agent skills";
      homepage = "https://github.com/anthropics/skills";
      license = [lib.licenses.asl20 lib.licenses.ofl];
      platforms = lib.platforms.unix;
    };
  }
