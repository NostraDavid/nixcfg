{
  fetchFromGitHub,
  lib,
  python3,
  stdenvNoCC,
}: let
  # Only ship skill folders with applicable redistribution licenses.
  skills = {
    build-chatgpt-app = {
      dir = "plugins/openai-developers/skills/build-chatgpt-app";
      license = "plugins/openai-developers/skills/build-chatgpt-app/LICENSE.txt";
    };
    supabase-postgres-best-practices = {
      dir = "plugins/supabase/skills/supabase-postgres-best-practices";
      license = "plugins/supabase/LICENSE";
    };
  };
in
  stdenvNoCC.mkDerivation {
    pname = "openai-plugin-skills";
    version = "0-unstable-2026-12-09";
    src = fetchFromGitHub {
      owner = "openai";
      repo = "plugins";
      rev = "535d6314a63d393be38c2c2f5d7dc1e642486cfd";
      hash = "sha256-KqaHAagdJIyW0fR6ebEkPMwHdS8kgdUMgLbNoVvgqA8=";
    };

    nativeBuildInputs = [python3];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      ${lib.concatStringsSep "\n" (lib.mapAttrsToList (name: skill: ''
          dest="$out/openai-${name}"
          mkdir -p "$dest/agents"
          cp "${skill.dir}/SKILL.md" "$dest/"
          cp "${skill.license}" "$dest/LICENSE.txt"
          cp -R "${skill.dir}/references" "$dest/"
          if [ -d "${skill.dir}/scripts" ]; then
            cp -R "${skill.dir}/scripts" "$dest/"
          fi
          printf 'policy:\n  allow_implicit_invocation: false\n' > "$dest/agents/openai.yaml"
          python ${../adapt-imported-skill.py} "$dest/SKILL.md" ${lib.escapeShellArg name} openai
        '')
        skills)}
      runHook postInstall
    '';

    passthru = {
      skillNames = map (name: "openai-${name}") (builtins.attrNames skills);
      updateSkipReason = "Review the selected skill instructions, scripts, and licenses before updating.";
    };

    meta = {
      description = "Explicit-use ChatGPT app design and PostgreSQL skills from the OpenAI plugin catalog";
      homepage = "https://github.com/openai/plugins";
      license = [lib.licenses.asl20 lib.licenses.mit];
      platforms = lib.platforms.unix;
    };
  }
