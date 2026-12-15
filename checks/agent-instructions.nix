{
  pkgs,
  homeFiles,
  workHomeFiles,
}: let
  catalog = builtins.fromJSON (builtins.readFile ../dotfiles/agents/skills.json);
  # Keep the skill's relative references to the native issue templates intact.
  sources = pkgs.lib.fileset.toSource {
    root = ../.;
    fileset = pkgs.lib.fileset.unions [../dotfiles/agents ../.forgejo];
  };
  alias = name: catalog.aliases.${name} or name;
  encodingUrl = "https://openaipublic.blob.core.windows.net/encodings/o200k_base.tiktoken";
  encodingData = pkgs.fetchurl {
    url = encodingUrl;
    sha256 = "446a9538cb6c348e3516120d7c08b09f57c36495e2acfffe59a5bf8b0cfb1a2d";
  };
  wanted =
    builtins.concatMap
    (client: map (name: ".${client}/skills/${alias name}") (builtins.attrNames catalog.aliases))
    ["codex" "copilot" "config/opencode"]
    ++ map (name: ".agents/skills/${alias name}") (builtins.attrNames catalog.aliases)
    ++ [".local/bin/generate_gitignore"]
    ++ instructionPaths;
  instructionPaths = [
    "AGENTS.md"
    ".agents/instructions"
    ".agents/audio-notify"
    ".codex/AGENTS.md"
    ".copilot/copilot-instructions.md"
    ".config/opencode/AGENTS.md"
  ];
  workLinks = builtins.listToAttrs (map (name: {
      inherit name;
      value = toString workHomeFiles.${name}.source;
    })
    instructionPaths);
  links = builtins.listToAttrs (map (name: {
      inherit name;
      value = toString homeFiles.${name}.source;
    })
    wanted);
in
  pkgs.runCommand "agent-instructions-check" {
    nativeBuildInputs = [pkgs.git (pkgs.python3.withPackages (ps: [ps.pyyaml ps.tiktoken]))];
    AGENT_SOURCE = "${sources}/dotfiles/agents";
    DESCRIPTION_REWRITER = ../features/dotfiles/skill-descriptions.py;
    TRIGGER_CASES = ./skill-trigger-cases.json;
    AGENT_LINKS = pkgs.writeText "agent-skill-links.json" (builtins.toJSON links);
    WORK_AGENT_LINKS = pkgs.writeText "work-agent-instruction-links.json" (builtins.toJSON workLinks);
  } ''
    export TIKTOKEN_CACHE_DIR="$TMPDIR/tiktoken"
    mkdir -p "$TIKTOKEN_CACHE_DIR"
    cp ${encodingData} "$TIKTOKEN_CACHE_DIR/${builtins.hashString "sha1" encodingUrl}"
    python ${./test_agent_instructions.py}
    touch "$out"
  ''
