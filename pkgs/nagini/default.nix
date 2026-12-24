{
  fetchPypi,
  jdk17_headless,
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

  # Nagini 1.3.1 pins mypy 1.5.0. With mypy 2.x a warm `.mypy_cache_strict`
  # leaves module trees without a path, so the second run crashes in
  # `typeinfo.check`. Use the pure-Python wheel instead of nixpkgs' mypy.
  mypy = python.buildPythonPackage rec {
    pname = "mypy";
    version = "1.5.0";
    format = "wheel";

    src = fetchPureWheel {
      inherit pname version;
      hash = "sha256-abMtDe3SEbgPG3Q1ZE4e+DAzoq8qxlrc3IfDjbaKhr4=";
    };

    dependencies = with python; [
      mypy-extensions
      typing-extensions
    ];
    pythonImportsCheck = ["mypy"];
  };
in
  python.buildPythonApplication rec {
    pname = "nagini";
    version = "1.3.1";
    format = "wheel";

    src = fetchPureWheel {
      inherit pname version;
      hash = "sha256-VthcmlW6o6dp2EkTj/LknAoWJ0JOaArqlvdvzpbEIGw=";
    };

    dependencies = with python; [
      jpype1
      mypy
      pyzmq
      toposort
      z3-solver
    ];

    # The wheel metadata pins jpype1==1.7.1 and z3-solver==4.8.7.0. nixpkgs
    # supplies 1.6.0 and 5.4.1; the install check runs a real verification to
    # confirm those versions still work.
    dontCheckRuntimeDeps = true;

    pythonImportsCheck = [
      "nagini_contracts"
      "nagini_translation"
    ];

    # Nagini discovers Java and Z3 through the environment.
    postFixup = ''
      for bin in nagini nagini_client nagini_lsp nagini_mcp; do
        wrapProgram "$out/bin/$bin" \
          --set JAVA_HOME "${jdk17_headless}" \
          --set Z3_EXE "${python.z3-solver.out}/bin/z3"
      done
    '';

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      ${python.python.interpreter} -c 'import importlib.metadata as m; assert m.version("nagini") == "${version}"'
      "$out/bin/nagini" --help >/dev/null
      "$out/bin/nagini" ${./check.py} | grep -F 'Verification successful'
      runHook postInstallCheck
    '';

    meta = {
      description = "Static verifier for Python 3 based on the Viper verification infrastructure";
      homepage = "https://github.com/viperproject/nagini";
      license = lib.licenses.mpl20;
      mainProgram = "nagini";
      platforms = lib.platforms.unix;
    };
  }
