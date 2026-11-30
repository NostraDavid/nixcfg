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
      hash = "sha256-TnH3AaHTidX358AhzZQLl7/EZvS9ZNXg3Xb074Hlmrg=";
    };
    aarch64-linux = {
      platform = "manylinux_2_28_aarch64";
      hash = "sha256-iBTxqaok0pGwf0qTSw+lfd9yN2VS8dtOf2GpmSPebN8=";
    };
    x86_64-darwin = {
      platform = "macosx_10_12_x86_64";
      hash = "sha256-GcuxlVUinVIyy9JGrhG3wZQd74QEi/OHGCbbc+ccyMI=";
    };
    aarch64-darwin = {
      platform = "macosx_11_0_arm64";
      hash = "sha256-qjlEYPFe3TjO4xlR1Wu/HSJq2i3qe6qu03Pj6etGwlo=";
    };
  };
  wheel =
    if hostPlatform.isLinux && !hostPlatform.isGnu
    then throw "model2vec-rs: Linux wheels require glibc"
    else wheels.${hostPlatform.system} or (throw "model2vec-rs: unsupported system ${hostPlatform.system}");

  model2vec-rs = python3Packages.buildPythonPackage rec {
    pname = "model2vec-rs";
    version = "0.5.1";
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
    version = "0.11.0";
    pyproject = true;
    src = fetchPypi {
      inherit pname version;
      hash = "sha256-bUMu943FcE8yldHGevG3UiYfyRAapR70RvLx17oee90=";
    };
    build-system = with python3Packages; [setuptools setuptools-scm];
    dependencies = with python3Packages; [jinja2 joblib model2vec-rs numpy safetensors tokenizers tqdm huggingface-hub];
    pythonImportsCheck = ["model2vec"];
    meta = {
      description = "Static text embeddings for local semantic retrieval";
      homepage = "https://github.com/MinishLab/model2vec";
      license = lib.licenses.mit;
      platforms = builtins.attrNames wheels;
      badPlatforms = [lib.systems.inspect.patterns.isMusl];
    };
  }
