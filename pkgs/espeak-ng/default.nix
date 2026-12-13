{
  espeak-ng,
  lib,
  mbrola,
  fetchFromGitHub,
  nix-update-script,
  asyncSupport ? true,
  klattSupport ? true,
  mbrolaSupport ? false,
  pcaudiolibSupport ? true,
  sonicSupport ? true,
  speechPlayerSupport ? true,
}:
(espeak-ng.override {
  inherit asyncSupport klattSupport mbrolaSupport pcaudiolibSupport sonicSupport speechPlayerSupport;
}).overrideAttrs (finalAttrs: old: {
  version = "1.52.0-unstable-2026-12-13";
  src = fetchFromGitHub {
    owner = "espeak-ng";
    repo = "espeak-ng";
    rev = "d16b1fcc1c24b4dfaed552605d64c4c5d393f64b";
    hash = "sha256-3qwW1dStOG6emuZDTium03BW7IEpEgD4vPZwxDgakW0=";
  };
  # Upstream includes the backports and searches XDG paths for MBROLA voices.
  # Only the MBROLA executable still needs an absolute Nix path.
  patches = [];
  postPatch =
    (old.postPatch or "")
    + lib.optionalString mbrolaSupport ''
      substituteInPlace src/libespeak-ng/mbrowrap.c \
        --replace-fail 'execlp("mbrola",' 'execlp("${lib.getExe' mbrola "mbrola"}",'
    ''
    + ''
      printf '\n' >> dictsource/nl_list
      cat ${../../dotfiles/espeak-ng-1.52.0/nl_extra} >> dictsource/nl_list
    '';
  passthru =
    old.passthru
    // {
      updateScript = nix-update-script {
        extraArgs = ["--version" "branch"];
      };
    };
  postInstall =
    (old.postInstall or "")
    + ''
      test "$($out/bin/espeak-ng --path="$out/share" -q -v nl -x nixcfg)" = \
        "$($out/bin/espeak-ng --path="$out/share" -q -v nl -x 'niks config')"
    '';
  meta =
    old.meta
    // {
      changelog = "https://github.com/espeak-ng/espeak-ng/blob/${finalAttrs.src.rev}/ChangeLog.md";
    };
})
