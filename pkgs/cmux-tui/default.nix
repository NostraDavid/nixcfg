{
  fetchurl,
  lib,
  stdenvNoCC,
}: let
  rev = "776d6d9cf6d130ac92e235cd433d4809e9cc06df";
  assets = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-kqPJ9fhzZ2tuWoyvJl4EC3V1sfLrTEt2lhDBs+kKN6M=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-musl";
      hash = "sha256-+6L+ZUWYlqFXvWHzdlmG2oESqNRSrhbWxWNZxNpRJ1A=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-3vIou8hM2+6NkNcatPPsrRSzwyzQqjdHGIIrBZNYQYE=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-GaBqxNaMsIc6BtGNO5UcRXbZa3eqgOOOj0EayhBOdLs=";
    };
  };
  system = stdenvNoCC.hostPlatform.system;
  asset = assets.${system} or (throw "cmux-tui: unsupported platform ${system}");
in
  stdenvNoCC.mkDerivation {
    pname = "cmux-tui";
    version = "0.1.0-unstable-2026-12-14";
    src = fetchurl {
      url = "https://files.cmux.com/cmux-tui/${rev}/cmux-tui-${asset.target}";
      inherit (asset) hash;
    };
    dontUnpack = true;
    dontBuild = true;
    dontFixup = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 "$src" "$out/bin/cmux"
      runHook postInstall
    '';

    doInstallCheck = stdenvNoCC.buildPlatform.canExecute stdenvNoCC.hostPlatform;
    installCheckPhase = ''
      runHook preInstallCheck
      "$out/bin/cmux" --version | grep -F '${rev}'
      "$out/bin/cmux" --help > /dev/null
      runHook postInstallCheck
    '';

    meta = {
      description = "Terminal multiplexer with workspaces, split panes and a control socket";
      homepage = "https://cmux.com/docs/tui";
      license = lib.licenses.mit;
      mainProgram = "cmux";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  }
