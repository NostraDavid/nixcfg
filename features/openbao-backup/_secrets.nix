{
  config,
  inputs,
  unstable,
  ...
}: let
  ciphertext = "${config.xdg.stateHome}/nixcfg/secrets/openbao-maintenance.enc";
in {
  imports = [inputs.sops-nix.homeManagerModules.sops];
  home.packages = [unstable.sops];

  # Wodan receives this file locally. Evaluation and CI have no access to it.
  sops = {
    validateSopsFiles = false;
    age.keyFile = "${config.xdg.configHome}/nixcfg/age/wodan.txt";
    secrets.openbao-maintenance = {
      sopsFile = ciphertext;
      format = "binary";
      mode = "0400";
      path = "${config.home.homeDirectory}/.ssh/openbao-maintenance";
    };
  };

  # Leave existing installations alone until the encrypted key is enrolled.
  systemd.user.services.sops-nix = {
    Unit.ConditionPathExists = ciphertext;
    Service = {
      UMask = "0077";
      RemainAfterExit = true;
    };
  };
}
