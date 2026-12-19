{
  lib,
  fetchPypi,
  autoPatchelfHook,
  gcc,
  python3Packages,
  stdenvNoCC,
}: let
  # NixOS 26.11 supplies the MCP 2.3 stack required by Semble.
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

  # Keep Semble on its supported series until it accepts Model2Vec 0.13.
  model2vec =
    (import ../model2vec {
      inherit autoPatchelfHook fetchPypi gcc lib stdenvNoCC;
      python3Packages = python;
    }).overridePythonAttrs (old: rec {
      version = "0.12.1";
      pyproject = null;
      format = "wheel";
      build-system = [];
      src = fetchPureWheel {
        inherit (old) pname;
        inherit version;
        hash = "sha256-wzJ3v9Xz/x7xXKIYsMmmN0i1ar+IOydlqnXya2vkF+Q=";
      };
    });

  vicinity = python.buildPythonPackage rec {
    pname = "vicinity";
    version = "0.5.0";
    format = "wheel";

    src = fetchPureWheel {
      inherit pname version;
      hash = "sha256-DxxNNZZwYbgW2810FhDImBuh4QKTXh/44jk3BKyC9nc=";
    };

    dependencies = with python; [
      numpy
      tqdm
    ];

    pythonImportsCheck = [
      "vicinity"
    ];
  };

  semble-grammars = python.buildPythonPackage rec {
    pname = "semble-grammars";
    version = "0.1.2";
    format = "wheel";

    src = fetchPypi {
      pname = "semble_grammars";
      inherit version format;
      dist = "py3";
      python = "py3";
      abi = "none";
      platform = "manylinux2014_x86_64";
      hash = "sha256-wEBZXKThF5aaNJgH3OBcGlHbs2joDegLAFU5/YbvnAc=";
    };

    dependencies = with python; [
      tree-sitter
    ];

    pythonImportsCheck = [
      "semble_grammars"
    ];
  };
in
  python.buildPythonApplication rec {
    pname = "semble";
    version = "0.9.2";
    format = "wheel";

    src = fetchPureWheel {
      inherit pname version;
      hash = "sha256-9ZFwmngzNqozE5xxFVSTZxi/K4tXfaOB2xd3SgLJdAU=";
    };

    dependencies = with python; [
      huggingface-hub
      mcp
      model2vec
      numpy
      pathspec
      pydantic
      pydantic-core
      scipy # model2vec[sparse]
      tree-sitter
      questionary
      tqdm
      semble-grammars
      vicinity
    ];

    pythonImportsCheck = [
      "semble"
      "semble.mcp"
    ];

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      SOURCE_DATE_EPOCH= _PYTHON_SYSCONFIGDATA_NAME= "$out/bin/semble" --version | grep -Fx '${version}'
      ${python.python.interpreter} ${./check-mcp.py} "$out/bin/semble"
      runHook postInstallCheck
    '';

    # Interactive shells can leak empty values that break sysconfig and NumPy.
    postFixup = ''
      wrapProgram $out/bin/semble \
        --unset _PYTHON_SYSCONFIGDATA_NAME \
        --run 'if [[ -z "''${SOURCE_DATE_EPOCH:-}" ]]; then unset SOURCE_DATE_EPOCH; fi'
    '';

    meta = {
      description = "Fast and accurate code search for agents";
      homepage = "https://github.com/MinishLab/semble";
      license = lib.licenses.mit;
      mainProgram = "semble";
      platforms = ["x86_64-linux"];
    };
  }
