#!/usr/bin/env bash
# Sourced by the NixOS recipes before invoking sudo.
opts=()
infra="$HOME/dev/Thaumatorium/proxmox-infra/trunk"
site="$infra/infra/workstations/site"
if [[ -d $infra ]]; then
    for file in "$site"/{settings.json,frigg.pub,wodan.pub,pihole.crt} \
        "$infra"/certs/{freeipa,forgejo-ca}.crt \
        "$infra"/infra/workstations/dotfiles/{client_ids,discovery-client-id,ssh-frigg.conf,ssh-wodan.conf}; do
        if [[ ! -r $file ]]; then
            printf 'Incomplete workstation profile: missing %s\n' "$file" >&2
            exit 1
        fi
    done
    opts+=(
        --no-write-lock-file
        --override-input workstation-site "path:$site"
        --override-input workstation-certs "path:$infra/certs"
    )
fi
