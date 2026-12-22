{
  fetchFromGitHub,
  fetchurl,
  lib,
  linkFarm,
  model2vec,
  python3Packages,
}:
python3Packages.buildPythonApplication rec {
  pname = "engrim";
  version = "1.5.1";
  pyproject = true;
  src = fetchFromGitHub {
    owner = "timgordontg";
    repo = "engrim";
    tag = "v${version}";
    hash = "sha256-vqJTrr3L+W+snaFPBPyjnwWifg8E+vsbnfCxtbI6QW0=";
  };
  build-system = [python3Packages.setuptools];
  dependencies = [model2vec];
  passthru.model = import ./model.nix {inherit fetchurl linkFarm;};
  makeWrapperArgs = ["--set-default" "ENGRIM_EMBED_MODEL" (toString passthru.model)];
  nativeCheckInputs = [python3Packages.pytestCheckHook];
  # The doctor test resolves the installed CLI after repairing its hooks.
  preCheck = ''
    export PATH="$out/bin:$PATH"
  '';
  env.ENGRIM_EMBED = "off";
  pythonImportsCheck = ["engrim" "engrim.mcp_server"];
  meta = {
    description = "Project-scoped episodic memory and MCP server for coding agents";
    homepage = "https://github.com/timgordontg/engrim";
    license = lib.licenses.mit;
    mainProgram = "engrim";
  };
}
