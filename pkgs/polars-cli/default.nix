{
  autoPatchelfHook,
  fetchurl,
  lib,
  stdenv,
  stdenvNoCC,
  unzip,
}: let
  version = "0.10.0";
  # Upstream publishes one prebuilt wheel per platform and no source distribution,
  # so each download is pinned separately (ADR 0010). The bytes differ per platform.
  wheels = {
    x86_64-linux = {
      url = "https://files.pythonhosted.org/packages/74/71/8b2f474a41202d5f432f7f70d3ba94a713d47960df8b9173a5d66458af04/polars_cli-0.10.0-py3-none-manylinux_2_17_x86_64.manylinux2014_x86_64.whl";
      hash = "sha256-QQCpipZMs1ELTBhpzk1yvwHNEH/b3NlphoZNMigN838=";
    };
    aarch64-linux = {
      url = "https://files.pythonhosted.org/packages/66/34/51378d4d04c4075898ace92abb0996be6bf8231fa4eb1be14119ff6e82cb/polars_cli-0.10.0-py3-none-manylinux_2_17_aarch64.manylinux2014_aarch64.whl";
      hash = "sha256-LVe5+mo7/pJgHbpVUaAZWqNvKO633KtyuBumq4/URhQ=";
    };
    x86_64-darwin = {
      url = "https://files.pythonhosted.org/packages/15/f6/169f6dbdf0f3216ce84876ee76a0f886bbb841dc05ee4ef493e94a611476/polars_cli-0.10.0-py3-none-macosx_10_14_x86_64.whl";
      hash = "sha256-cW8uEmuiWqjBQVFo/MsgSlciwABGcSYgL0o6/DbGUno=";
    };
    aarch64-darwin = {
      url = "https://files.pythonhosted.org/packages/24/f2/b66d9c6240fbff9958e798ec030817a5c075cc45dca34530524805a896b7/polars_cli-0.10.0-py3-none-macosx_11_0_arm64.whl";
      hash = "sha256-igtwoY+m7/WWuAsS3R02XJqYj0GoXDm5/La6gvPh3Bk=";
    };
  };
  inherit (stdenvNoCC) hostPlatform buildPlatform;
  wheel = wheels.${hostPlatform.system} or (throw "polars-cli: unsupported system ${hostPlatform.system}");
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "polars-cli";
    inherit version;

    src = fetchurl {
      inherit (wheel) url hash;
    };

    nativeBuildInputs = [unzip] ++ lib.optionals hostPlatform.isLinux [autoPatchelfHook];
    buildInputs = lib.optionals hostPlatform.isLinux [stdenv.cc.cc.lib];
    # stdenv cannot unpack a wheel; the archive holds the binary and its metadata.
    unpackPhase = ''
      runHook preUnpack
      unzip "$src"
      runHook postUnpack
    '';
    sourceRoot = ".";
    dontBuild = true;
    dontStrip = true;

    installPhase = ''
      runHook preInstall
      # The wheel carries one native binary and no importable Python module.
      install -Dm755 polars_cli-${finalAttrs.version}.data/scripts/polars "$out/bin/polars"
      install -Dm644 polars_cli-${finalAttrs.version}.dist-info/licenses/LICENSE "$out/share/licenses/polars-cli/LICENSE"
      runHook postInstall
    '';

    doInstallCheck = buildPlatform.canExecute hostPlatform;
    installCheckPhase = ''
      runHook preInstallCheck
      "$out/bin/polars" --version
      runHook postInstallCheck
    '';

    meta = {
      description = "Run SQL on files with the Polars query engine";
      homepage = "https://github.com/pola-rs/polars";
      changelog = "https://github.com/pola-rs/polars/releases?q=polars-cli";
      license = lib.licenses.mit;
      mainProgram = "polars";
      platforms = builtins.attrNames wheels;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
