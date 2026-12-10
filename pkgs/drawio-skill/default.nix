{
  fetchFromGitHub,
  fetchurl,
  lib,
  python3,
  stdenvNoCC,
}: let
  shapeIndexLicense = fetchurl {
    url = "https://www.apache.org/licenses/LICENSE-2.0.txt";
    hash = "sha256-z8d0m5b2O9McPEK1xHG/dWgUBT6EfBDz6wA0F7xSPTA=";
  };
in
  stdenvNoCC.mkDerivation {
    pname = "drawio-skill";
    version = "3.5.0";
    src = fetchFromGitHub {
      owner = "agents365-ai";
      repo = "drawio-skill";
      rev = "ae1a42fefc0aa0931df268e48430579f795d6a04";
      hash = "sha256-QfvRAvVg3KQZ3r54YQOdHi+8EGLDhlj//34A/kqYbeE=";
    };

    nativeBuildInputs = [python3];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      dest="$out/drawio-skill"
      cp -R skills/drawio-skill "$dest"
      cp ${shapeIndexLicense} "$dest/data/LICENSE-APACHE-2.0.txt"

      # Use the caller's existing permissions; do not activate installer metadata.
      sed -i -e '/^allowed-tools: /d' -e '/^metadata: /d' "$dest/SKILL.md"
      sed -i '/--no-sandbox/d' "$dest/references/troubleshooting.md"
      substituteInPlace "$dest/agents/openai.yaml" \
        --replace-fail 'allow_implicit_invocation: true' 'allow_implicit_invocation: false'
      substituteInPlace "$dest/SKILL.md" \
        --replace-fail '# Draw.io Architecture Studio' '# Draw.io Architecture Studio

      > Managed by nixcfg: use local files and local shapes by default. Run helpers
      > by absolute path from the project directory. If native rendering is
      > unavailable, deliver validated `.drawio` XML without a PNG. Keep the
      > sandbox enabled and use timelapse only with trusted Git history.
      > Ask before installing tools, querying live infrastructure, fetching icons,
      > registering MCP, or sharing diagrams. Loading a diagram in a hosted viewer
      > counts as sharing it: the URL fragment contains the diagram itself.'
      runHook postInstall
    '';

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      export PYTHONDONTWRITEBYTECODE=1
      cat >diagram-smoke.json <<'JSON'
      {
        "schema": "drawio-skill/diagram-ir/v1",
        "metadata": {"title": "Local smoke test"},
        "nodes": [
          {"id": "client", "label": "Client", "kind": "service", "properties": {}},
          {"id": "api", "label": "API", "kind": "service", "properties": {}}
        ],
        "edges": [
          {"id": "request", "source": "client", "target": "api", "label": "Request", "kind": "calls", "properties": {}}
        ]
      }
      JSON
      scripts="$out/drawio-skill/scripts"
      python "$scripts/diagramctl.py" build diagram-smoke.json --from ir -o diagram-smoke.drawio
      python "$scripts/validate.py" diagram-smoke.drawio
      grep -Fq 'Request' diagram-smoke.drawio
      runHook postInstallCheck
    '';

    passthru = {
      skillNames = ["drawio-skill"];
      updateSkipReason = "Review upstream agent instructions, scripts, and licenses before updating.";
    };

    meta = {
      description = "Agent skill for editable draw.io diagrams and offline structural checks";
      homepage = "https://github.com/agents365-ai/drawio-skill";
      license = [lib.licenses.mit lib.licenses.asl20];
      platforms = lib.platforms.unix;
    };
  }
