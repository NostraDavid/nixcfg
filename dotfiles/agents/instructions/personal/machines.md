# Physical machines

`nixcfg/hosts/physical/` contains the six workstation definitions. Bragi, Donar,
Frigg and Wodan use NixOS with Home Manager. Mimir2 uses standalone Home Manager
on Debian; Loki uses nix-darwin. Determine the active profile from the host
entrypoint, not the machine name.

Wodan provides the local lab bridge and virtualization, OpenBao off-host
maintenance and Pi-hole certificate monitoring. Its lab is not the production
Proxmox node. Check `nixcfg/hosts/physical/wodan/_proxmox-lab-host.nix` and
`infra/proxmox-lab/settings.nix` together when changing lab networking.

Run ordinary checks and deployment recipes from the management workstation in
the owning checkout. The Proxmox node manages VM resources; guest disks belong
to the guest. Verify the execution host, target and device before proposing
storage changes.
