{
  autoPatchelfHook,
  fetchPypi,
  gcc,
  lib,
  python3Packages,
  stdenvNoCC,
}: let
  inherit (stdenvNoCC) hostPlatform;
  wheels = {
    x86_64-linux = {
      platform = "manylinux_2_28_x86_64";
      hash = "sha256-/5Ohemy6BpePha4vZfBCsHBsVukAx1MtIOPlystlPs4=";
    };
    aarch64-linux = {
      platform = "manylinux_2_28_aarch64";
      hash = "sha256-ZsySKD8R0TONEQcmein8c0BDmdgyzGy7+zsbl1k04NA=";
    };
    x86_64-darwin = {
      platform = "macosx_10_12_x86_64";
      hash = "sha256-27RUuP06r35Ulrb4F2YLx8YCAO8U34SAxGqbun3Nvk0=";
    };
    aarch64-darwin = {
      platform = "macosx_11_0_arm64";
      hash = "sha256-G08CK2/LTlbaTFAl7TFL/CnRMOVN4n0benlplEF0t6k=";
    };
  };
  wheel =
    if hostPlatform.isLinux && !hostPlatform.isGnu
    then throw "model2vec-rs: Linux wheels require glibc"
    else wheels.${hostPlatform.system} or (throw "model2vec-rs: unsupported system ${hostPlatform.system}");

  model2vec-rs = python3Packages.buildPythonPackage rec {
    pname = "model2vec-rs";
    version = "0.6.1";
    format = "wheel";

    src = fetchPypi {
      inherit version format;
      inherit (wheel) platform hash;
      pname = "model2vec_rs";
      dist = "cp310";
      python = "cp310";
      abi = "abi3";
    };

    nativeBuildInputs = lib.optionals hostPlatform.isLinux [autoPatchelfHook];
    buildInputs = lib.optionals hostPlatform.isLinux [gcc.cc.lib];
    dependencies = [python3Packages.numpy];
    pythonImportsCheck = ["model2vec_rs"];
    meta.sourceProvenance = [lib.sourceTypes.binaryNativeCode];
  };
in
  python3Packages.buildPythonPackage rec {
    pname = "model2vec";
    version = "0.12.1";
    pyproject = true;
    src = fetchPypi {
      inherit pname version;
      hash = "sha256-iXlftOVvdkKJI1RSxELZ9vX7wN+fas06jN2t8MCik58=";
    };
    build-system = with python3Packages; [setuptools setuptools-scm];
    dependencies = with python3Packages; [jinja2 joblib model2vec-rs numpy pyyaml safetensors tokenizers tqdm huggingface-hub];
    pythonImportsCheck = ["model2vec"];
    meta = {
      description = "Static text embeddings for local semantic retrieval";
      homepage = "https://github.com/MinishLab/model2vec";
      license = lib.licenses.mit;
      platforms = builtins.attrNames wheels;
      badPlatforms = [lib.systems.inspect.patterns.isMusl];
    };
  }
