#!/usr/bin/env bash
# Publish a local SOPS file only after both recipients recovered the original.
set -euo pipefail
set +x
umask 077
ssh_key="$HOME/.ssh/openbao-maintenance"
key="$HOME/.config/nixcfg/age/wodan.txt"
encrypted="$HOME/.local/state/nixcfg/secrets/openbao-maintenance.enc"
recovery=${1:?Supply the path to the dedicated offline age identity}

private_file() {
    [[ -f $1 && ! -L $1 && -O $1 && $(stat -c '%a' "$1") =~ ^[46]00$ ]] || {
        echo 'Expected a private regular file owned by the current user' >&2
        exit 1
    }
}

[[ ! -e "$encrypted" && ! -L "$encrypted" ]] || {
    echo 'Already enrolled. Refusing to replace encrypted state.' >&2
    exit 1
}
private_file "$ssh_key"
private_file "$recovery"
ssh-keygen -y -P '' -f "$ssh_key" | cut -d ' ' -f1-2 | cmp -s - <(cut -d ' ' -f1-2 "$ssh_key.pub")
backup=$(age-keygen -y "$recovery")
existing="$HOME/.local/state/nixcfg/openbao/recovery.agekey"
if [[ -f $existing && $(age-keygen -y "$existing") == "$backup" ]]; then
    echo 'Use a separate recovery identity for workstation secrets' >&2
    exit 1
fi

for dir in "${key%/*}" "${encrypted%/*}"; do
    mkdir -p "$dir"
    [[ -O $dir && ! -L $dir && $(stat -c '%a' "$dir") == 700 ]] || {
        echo 'Expected a private directory with mode 0700' >&2
        exit 1
    }
done
if [[ ! -e $key && ! -L $key ]]; then
    age-keygen -o "$key"
fi
private_file "$key"
machine=$(age-keygen -y "$key")
[[ $machine != "$backup" ]] || {
    echo 'The two age identities must be independent' >&2
    exit 1
}

tmp=$(mktemp "${encrypted}.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
env -i HOME="$HOME" PATH="$PATH" sops encrypt --input-type binary --output-type binary \
    --age "$machine,$backup" "$ssh_key" >"$tmp"
for identity in "$key" "$recovery"; do
    env -i HOME="$HOME" PATH="$PATH" SOPS_AGE_KEY_FILE="$identity" \
        sops decrypt --input-type binary --output-type binary "$tmp" | cmp -s "$ssh_key" -
done
ln -T "$tmp" "$encrypted"
