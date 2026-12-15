{pkgs}: let
  # Resolve the same relative library link as the installed skill.
  sources = pkgs.lib.fileset.toSource {
    root = ../.;
    fileset = pkgs.lib.fileset.unions [
      ../.forgejo
      ../dotfiles/agents/.agents/forgejo-tickets
    ];
  };
in
  pkgs.runCommand "forgejo-tickets-check" {
    nativeBuildInputs = [
      pkgs.forgejo-cli
      (pkgs.python3.withPackages (ps: [ps.pyyaml]))
    ];
    SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
    TICKET_LIBRARY = "${sources}/dotfiles/agents/.agents/forgejo-tickets/assets/library";
  } ''
    umask 077
    fj version
    for server in ${pkgs.lib.getExe pkgs.forgejo-lts} ${pkgs.lib.getExe pkgs.forgejo}; do
      "$server" --version
      TEST_FORGEJO="$server" timeout 180 python3 -I ${./test-forgejo-tickets.py} -v
    done
    touch "$out"
  ''
