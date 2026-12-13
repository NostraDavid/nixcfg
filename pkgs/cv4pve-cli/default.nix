{
  autoPatchelfHook,
  bashInteractive,
  coreutils,
  fetchurl,
  icu,
  installShellFiles,
  lib,
  makeWrapper,
  openssl,
  stdenv,
  stdenvNoCC,
  unzip,
  zlib,
}: let
  assets = {
    x86_64-linux = {
      target = "linux-x64";
      hash = "sha256-KBNbgK7MVjIVK8KfjvZ+vBqwUkkSYmLEPuguezGb+bk=";
    };
    aarch64-linux = {
      target = "linux-arm64";
      hash = "sha256-Skeb/PzQ4TQL1a26AFPJWyHhmmU3wBu3W93XadOZe3g=";
    };
    x86_64-darwin = {
      target = "osx-x64";
      hash = "sha256-2SVpCdHfwfrvs8bBK9g4Z8jMuhb4EpleaxMGCVVcNBc=";
    };
    aarch64-darwin = {
      target = "osx-arm64";
      hash = "sha256-ye5ItuBfkJOAoVpaMQqcJtEVe9lz7U+gblOlsdm8dy8=";
    };
  };
  inherit (stdenvNoCC) hostPlatform buildPlatform;
  asset = assets.${hostPlatform.system};
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "cv4pve-cli";
    version = "2.4.0";
    src = fetchurl {
      url = "https://github.com/Corsinvest/cv4pve-cli/releases/download/v${finalAttrs.version}/cv4pve-cli-${asset.target}.zip";
      inherit (asset) hash;
    };

    nativeBuildInputs = [unzip makeWrapper installShellFiles] ++ lib.optionals hostPlatform.isLinux [autoPatchelfHook];
    buildInputs = lib.optionals hostPlatform.isLinux [stdenv.cc.cc.lib];
    # The bundled .NET runtime loads these at runtime.
    runtimeDependencies = lib.optionals hostPlatform.isLinux [icu (lib.getLib openssl) zlib];
    sourceRoot = ".";
    dontBuild = true;
    dontStrip = true;
    # Upstream edits both shell profiles on first run and completion reset.
    # Isolate those writes from live dotfiles and restrict credentials from creation.
    installPhase = ''
      runHook preInstall
      install -Dm755 cv4pve-cli "$out/libexec/cv4pve-cli"
      makeWrapper "$out/libexec/cv4pve-cli" "$out/bin/cv4pve-cli" \
        --run 'umask 077
          export HOME="''${XDG_STATE_HOME:-$HOME/.local/state}/cv4pve-cli"
          ${coreutils}/bin/mkdir -p "$HOME" || exit 1'
      ln -s cv4pve-cli "$out/bin/pve"
      runHook postInstall
    '';

    # Generate the upstream shims after autoPatchelf has fixed the .NET app host.
    preFixup = lib.optionalString (buildPlatform.canExecute hostPlatform) ''
      installCompletions() {
        local shims="$TMPDIR/state/cv4pve-cli/.cv4pve/cli"
        XDG_STATE_HOME="$TMPDIR/state" "$out/bin/cv4pve-cli" --version
        sed 's/^complete .* cv4pve-cli$/& pve/' "$shims/completion.bash" > completion.bash
        {
          echo '#compdef cv4pve-cli pve'
          sed '/^compdef /d' "$shims/completion.zsh"
          echo '_cv4pve_cli_complete'
        } > completion.zsh
        installShellCompletion --cmd cv4pve-cli --bash completion.bash --zsh completion.zsh
        ln -s cv4pve-cli.bash "$out/share/bash-completion/completions/pve.bash"
      }
      postFixupHooks+=(installCompletions)
    '';

    doInstallCheck = buildPlatform.canExecute hostPlatform;
    installCheckPhase = ''
      runHook preInstallCheck
      export HOME="$TMPDIR/home" XDG_STATE_HOME="$TMPDIR/test-state"
      mkdir -p "$HOME"
      "$out/bin/cv4pve-cli" --version | grep -Fx '${finalAttrs.version}'
      "$out/bin/pve" get nodes --dry-run | grep -Fx 'GET /nodes'
      "$out/bin/pve" complete -- 'pve get ' | grep -Fx nodes
      ${bashInteractive}/bin/bash -ec 'source "$out/share/bash-completion/completions/pve.bash"; complete -p pve cv4pve-cli'
      test ! -e "$HOME/.bashrc"
      test ! -e "$HOME/.zshrc"
      test ! -e "$XDG_STATE_HOME/cv4pve-cli/.cv4pve/cli/config"
      runHook postInstallCheck
    '';

    meta = {
      description = "Manage Proxmox VE over HTTPS from the command line";
      homepage = "https://github.com/Corsinvest/cv4pve-cli";
      license = lib.licenses.mit;
      mainProgram = "cv4pve-cli";
      platforms = builtins.attrNames assets;
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  })
