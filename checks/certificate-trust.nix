{
  pkgs,
  unstable,
  flake,
}: let
  builders = import pkgs.path {
    system = pkgs.stdenv.hostPlatform.system;
    overlays = [];
  };
  upstream = import unstable.path {
    system = unstable.stdenv.hostPlatform.system;
    overlays = [];
  };
  profile = pkgs.buildEnv {
    name = "ca-python-profile";
    paths = [(pkgs.lib.hiPrio pkgs.python3Ca) (pkgs.python3.withPackages (_: []))];
  };
  chains = pkgs.fetchurl {
    # Pin the original 14-chain fixture; the incident site's archive changes over time.
    url = "https://raw.githubusercontent.com/galadran/we-have-a-problem.com/24ec06bbc38cedd378ded691610eb6dd4d9d3c6a/chains.zip";
    hash = "sha256-e5SZVpVfxQGjD02Y0vUT00wLu+kuKaloGUyW4JfOI0U=";
  };
  oldCertifi = pkgs.fetchurl {
    url = "https://files.pythonhosted.org/packages/12/90/3c9ff0512038035f59d279fddeb79f5f1eccd8859f06d6163c58798b9487/certifi-2024.8.30-py3-none-any.whl";
    hash = "sha256-kiggtT23pyV/+9o/WXJm1DUkWQPYBzfjT4pF/z4yMNg=";
  };
in
  assert pkgs.python3.drvPath == builders.python3.drvPath;
  assert pkgs.rustc.drvPath == builders.rustc.drvPath;
  assert pkgs.lib.versionAtLeast unstable.uv.version "0.13.5";
  assert pkgs.uv.drvPath == unstable.uv.drvPath && unstable.uv.drvPath == upstream.uv.drvPath;
  assert pkgs.lib.versionAtLeast upstream.cacert.version "3.131.1" -> unstable.cacert.drvPath == upstream.cacert.drvPath;
    pkgs.runCommand "certificate-trust-check" {
      nativeBuildInputs = [pkgs.python3Ca pkgs.openssl];
      CA_REPAIR_SCRIPT = ../scripts/repair-python-ca.py;
      CA_OLD_CERTIFI = oldCertifi;
      CA_CHAINS = chains;
      CA_NODE_PACKAGE = pkgs.nodejs_24;
      CA_BUNDLES = builtins.concatStringsSep " " [
        (toString flake.nixosConfigurations.wodan.config.environment.etc."ssl/certs/ca-certificates.crt".source)
        flake.homeConfigurations.mimir2.config.home.sessionVariables.SSL_CERT_FILE
      ];
    } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      ${unstable.uv}/bin/uvx --version
      ${unstable.uv}/bin/uv venv --offline --python ${pkgs.python3Ca}/bin/python "$TMPDIR/uv-venv"
      ${profile}/bin/python3 -m venv "$TMPDIR/venv"
      export CA_SEEDED_PIP="$TMPDIR/venv"
      # Keep the test CA confined to the disposable build directory.
      export CA_PRIVATE_ROOT="$TMPDIR/test-root.pem"
      openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
        -subj /CN=fixture.invalid -addext basicConstraints=critical,CA:TRUE \
        -keyout "$TMPDIR/test-key.pem" -out "$CA_PRIVATE_ROOT"
      python3 ${./test-ca-trust.py}
      openssl verify -no-CApath -no-CAstore -CAfile "$CA_PRIVATE_ROOT" "$CA_PRIVATE_ROOT"
      touch "$out"
    ''
