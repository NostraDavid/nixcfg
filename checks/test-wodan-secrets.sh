#!/usr/bin/env bash
# Only synthetic keys. Build before creating any key material.
set -euo pipefail
umask 077
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
enroll="$PWD/scripts/enroll-openbao-maintenance.sh"
export SECRETS_TEST_HOME="$work/home"
installer=$(nix build --impure --no-link --print-out-paths --file checks/wodan-secrets.nix)
export HOME="$SECRETS_TEST_HOME" XDG_RUNTIME_DIR="$work/runtime"
export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
unset SOPS_AGE_KEY SOPS_AGE_KEY_FILE SOPS_AGE_KEY_CMD SOPS_AGE_SSH_PRIVATE_KEY_FILE
cd "$work"
key="$XDG_CONFIG_HOME/nixcfg/age/wodan.txt"
encrypted="$XDG_STATE_HOME/nixcfg/secrets/openbao-maintenance.enc"
dest="$HOME/.ssh/openbao-maintenance"
mkdir -p "$XDG_RUNTIME_DIR" "$HOME/.ssh"
ssh-keygen -q -t ed25519 -N '' -f fixture
for recipient in recovery replacement; do
    age-keygen -o "$recipient" 2>/dev/null
done
cp fixture "$dest"
cp fixture.pub "$dest.pub"
chmod 0644 recovery
if bash "$enroll" recovery 2>/dev/null; then exit 1; fi
[[ ! -e $encrypted && ! -e $key ]]
chmod 0600 recovery
bash "$enroll" recovery
if bash "$enroll" recovery 2>/dev/null; then exit 1; fi
[[ $(stat -c '%a' "$encrypted") == 600 && $(stat -c '%a' "$key") == 600 ]]
old=$(age-keygen -y "$key")
new=$(age-keygen -y replacement)

verify() {
    [[ -L "$dest" && $(realpath "$dest") == "$XDG_RUNTIME_DIR/"* ]]
    [[ $(stat -Lc '%a:%u' "$dest") == "400:$(id -u)" ]]
    cmp -s fixture "$dest"
}
decrypt() {
    SOPS_AGE_KEY_FILE="$1" sops decrypt --input-type binary --output-type binary "$encrypted"
}
"$installer"
verify
echo 'Decryption, SSH link and owner-only permissions passed.'

rm -rf -- "$XDG_RUNTIME_DIR" "$HOME/.ssh" "$XDG_CONFIG_HOME/sops-nix"
mkdir -p "$XDG_RUNTIME_DIR"
"$installer"
verify
echo 'Reinstallation with an empty runtime directory passed.'

SOPS_AGE_KEY_FILE="$key" sops rotate --in-place --input-type binary --output-type binary \
    --rm-age "$old" --add-age "$new" "$encrypted"
if "$installer" >install.log 2>&1 || decrypt "$key" >/dev/null 2>&1; then
    echo 'Retired identity could still decrypt' >&2
    exit 1
fi
verify
mv replacement "$key"
"$installer"
verify
echo 'Rotation and rejection of the old key passed.'

rm -rf -- "$key" "$XDG_RUNTIME_DIR"
decrypt recovery | cmp -s fixture -
echo 'Recovery without the machine identity passed.'
