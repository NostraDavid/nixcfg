{
  lib,
  stdenvNoCC,
  fetchurl,
}: let
  assets = {
    x86_64-linux = {
      target = "linux-amd64";
      hash = "sha256-edJtMGwtP2Wwer++Buc9MriYEHCFoUoKmUMV5OuffDw=";
    };
    aarch64-linux = {
      target = "linux-arm64";
      hash = "sha256-RNtl67N0t1YZ+kjP59E/1T/rk1sKGS52d3pRzpx0kNw=";
    };
    x86_64-darwin = {
      target = "darwin-amd64";
      hash = "sha256-KPgrk3+hbLulx08Z5XQZHJauYcBHy8DttgMYLEHkbQk=";
    };
    aarch64-darwin = {
      target = "darwin-arm64";
      hash = "sha256-DlQfZU60RVgAQOJzHaYdM+YQELvI9WoZzHDXqrCEJl4=";
    };
  };
  system = stdenvNoCC.hostPlatform.system;
  asset = assets.${system} or (throw "Unsupported duls platform: ${system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "duls";
    version = "1.1.3";

    src = fetchurl {
      url = "https://github.com/baalimago/duls/releases/download/v${finalAttrs.version}/duls-v${finalAttrs.version}-${asset.target}";
      inherit (asset) hash;
    };
    licenseFile = fetchurl {
      url = "https://raw.githubusercontent.com/baalimago/duls/v${finalAttrs.version}/LICENSE";
      hash = "sha256-ZBiYP/zNkUVNXiPfBcSeAfLRWcbM9/MnKNDCMDnUcj4=";
    };

    dontUnpack = true;
    dontBuild = true;
    # Keep the upstream executable bytes intact.
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 "$src" "$out/bin/duls"
      install -Dm644 "$licenseFile" "$out/share/licenses/duls/LICENSE"
      runHook postInstall
    '';

    meta = {
      description = "Fast file tree inspector";
      homepage = "https://github.com/baalimago/duls";
      changelog = "https://github.com/baalimago/duls/releases/tag/v${finalAttrs.version}";
      license = lib.licenses.mit;
      mainProgram = "duls";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
