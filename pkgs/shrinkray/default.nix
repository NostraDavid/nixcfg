{
  fetchPypi,
  lib,
  python3Packages,
}: let
  python = python3Packages;

  fetchPureWheel = args:
    fetchPypi (args
      // {
        format = "wheel";
        dist = "py3";
        python = "py3";
        abi = "none";
        platform = "any";
      });
in
  python.buildPythonApplication rec {
    pname = "shrinkray";
    version = "26.9.13.0";
    format = "wheel";

    src = fetchPureWheel {
      inherit pname version;
      hash = "sha256-QXVUp8WqK4oEvqOgicK4MpRwVKEisy1WxERR+TaIKf0=";
    };

    dependencies = with python; [
      binaryornot
      black
      chardet
      click
      exceptiongroup
      humanize
      huggingface-hub
      libcst
      llama-cpp-python
      textual
      textual-plotext
      tree-sitter
      tree-sitter-language-pack
      trio
    ];

    # The wheel requires newer tree-sitter and tree-sitter-language-pack than
    # nixpkgs ships; the install check exercises the CLI against the versions
    # we have.
    dontCheckRuntimeDeps = true;

    pythonImportsCheck = ["shrinkray"];

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      "$out/bin/shrinkray" --help >/dev/null
      "$out/bin/shrinkray-worker" --help >/dev/null
      runHook postInstallCheck
    '';

    meta = {
      description = "Modern multi-format test-case reducer";
      homepage = "https://github.com/DRMacIver/shrinkray";
      changelog = "https://github.com/DRMacIver/shrinkray/blob/main/CHANGELOG.md";
      license = lib.licenses.mit;
      mainProgram = "shrinkray";
      platforms = lib.platforms.unix;
    };
  }
