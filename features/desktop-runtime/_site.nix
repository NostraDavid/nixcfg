# Only the selected data directories are inputs. Never import code from a private checkout.
{
  inputs,
  hostname,
  lib,
  main-user,
  ...
}: let
  site = inputs.workstation-site;
  certs = inputs.workstation-certs;
  data = lib.importJSON (site + "/settings.json");
  private = data != {};
  root = "/home/${main-user}/dev/Thaumatorium/proxmox-infra/trunk";
in
  if !private
  then {}
  else
    lib.mkMerge [
      {
        programs.ssh.knownHosts = lib.genAttrs ["frigg" "wodan"] (name: {
          hostNames = [name "${name}.local"];
          publicKeyFile = site + "/${name}.pub";
        });
        security.pki.certificateFiles = [
          (certs + "/freeipa.crt")
          (certs + "/forgejo-ca.crt")
        ];
        home-manager.users.${main-user} = {config, ...}: {
          home.file.".config/forgejo-cli/client_ids".source =
            lib.mkForce (config.lib.file.mkOutOfStoreSymlink "${root}/infra/workstations/dotfiles/client_ids");
        };
      }
      (lib.mkIf (hostname == "wodan") {
        networking.networkmanager.ensureProfiles.profiles.lab-bridge = {
          bridge.mac-address = data.bridgeMac;
          ipv4 = {
            dhcp-client-id = "01:${data.bridgeMac}";
            route1 = data.managementRoute;
          };
        };
        security.pki.certificateFiles = [(site + "/pihole.crt")];
      })
      (lib.mkIf (hostname == "donar") {
        home-manager.users.${main-user}.programs.plasma.configFile.bluedevilglobalrc.Adapters."${data.donarBluetooth}_powered" = true;
      })
    ]
