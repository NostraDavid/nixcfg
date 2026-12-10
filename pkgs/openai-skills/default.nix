{
  fetchFromGitHub,
  lib,
  python3,
  stdenvNoCC,
}: let
  # The upstream collection is deprecated. Keep only the reviewed standalone skills.
  names = ["cli-creator" "define-goal"];
in
  stdenvNoCC.mkDerivation {
    pname = "openai-skills";
    version = "0-unstable-2026-06-24";
    src = fetchFromGitHub {
      owner = "openai";
      repo = "skills";
      rev = "49f948faa9258a0c61caceaf225e179651397431";
      hash = "sha256-t4oGnFg0YpxJaQiFpgTiwYhaFoZK6wPDiqvHoG0bXiU=";
    };

    nativeBuildInputs = [python3];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      for name in ${lib.escapeShellArgs names}; do
        dest="$out/openai-$name"
        srcDir="skills/.curated/$name"
        mkdir -p "$dest/agents"
        cp "$srcDir/SKILL.md" "$srcDir/LICENSE.txt" "$dest/"
        if [ -d "$srcDir/references" ]; then
          cp -R "$srcDir/references" "$dest/"
        fi
        printf 'policy:\n  allow_implicit_invocation: false\n' > "$dest/agents/openai.yaml"
        python ${../adapt-imported-skill.py} "$dest/SKILL.md" "$name" openai
      done
      runHook postInstall
    '';

    passthru = {
      skillNames = map (name: "openai-${name}") names;
      updateSkipReason = "Archived skill collection; review successors before changing the pin.";
    };

    meta = {
      description = "Explicit-use CLI design and goal-setting skills from OpenAI";
      homepage = "https://github.com/openai/skills";
      license = lib.licenses.asl20;
      platforms = lib.platforms.unix;
    };
  }
