{
  lib,
  fetchPypi,
  cyrus_sasl,
  krb5,
  python312Packages,
}: let
  py = python312Packages;

  sasl = py.buildPythonPackage rec {
    pname = "sasl";
    version = "0.4a1";
    pyproject = true;
    src = fetchPypi {
      inherit pname version;
      hash = "sha256-aKF9dHf0EK1tFK/+q+37CpLxEn6kmUVBx7SvFjcop3E=";
    };

    build-system = [py.cython py.setuptools py.wheel];
    buildInputs = [cyrus_sasl];
    dependencies = [py.six];
    pythonImportsCheck = ["sasl"];
  };

  thrift = py.thrift.overridePythonAttrs (_: rec {
    version = "0.23.0";
    src = fetchPypi {
      pname = "thrift";
      inherit version;
      hash = "sha256-X0NEipLDbtakUASDVdEOIxoXh+TCiWXwj6usDrl4kUw=";
    };
  });

  thrift-sasl = py.buildPythonPackage rec {
    pname = "thrift_sasl";
    version = "0.4.3";
    pyproject = true;
    src = fetchPypi {
      inherit pname version;
      hash = "sha256-W91bdg2QoT2bOr/Ohz2wQlhhqo1r8lkS08wEZ6T3c9o=";
    };

    build-system = [py.setuptools];
    dependencies = [py.pure-sasl py.six thrift];
    pythonImportsCheck = ["thrift_sasl"];
  };
in
  py.buildPythonApplication rec {
    pname = "impala-shell";
    version = "4.6.0";
    pyproject = true;
    src = fetchPypi {
      pname = "impala_shell";
      inherit version;
      hash = "sha256-SeFkQZT35vfeWQo2h3mRvr9T8aWd2de3OlMniVuc5vw=";
    };

    build-system = [py.setuptools];
    dependencies = [
      py.bitarray
      py.configparser
      py.prettytable
      py.pykerberos
      py.setuptools
      py.six
      py.sqlparse
      py.wcwidth
      sasl
      thrift
      thrift-sasl
    ];

    # pykerberos provides the same `kerberos` module, under a different distribution name.
    pythonRemoveDeps = ["kerberos"];
    pythonRelaxDeps = ["bitarray" "configparser" "prettytable" "sqlparse" "wcwidth"];
    makeWrapperArgs = ["--prefix" "PATH" ":" (lib.makeBinPath [krb5])];
    pythonImportsCheck = ["impala_shell" "kerberos" "sasl" "thrift_sasl"];
    installCheckPhase = ''
      runHook preInstallCheck
      HOME="$TMPDIR" "$out/bin/impala-shell" --version
      runHook postInstallCheck
    '';

    meta = {
      description = "Apache Impala interactive shell";
      homepage = "https://impala.apache.org/";
      license = lib.licenses.asl20;
      mainProgram = "impala-shell";
      platforms = lib.platforms.linux ++ ["aarch64-darwin"];
    };
  }
