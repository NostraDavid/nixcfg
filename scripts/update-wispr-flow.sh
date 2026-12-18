#!/usr/bin/env bash
set -euo pipefail

cd "$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)"
recipe=pkgs/wispr-flow/default.nix
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$recipe" "$tmp/original"

curl -fsSL https://dl.wisprflow.com/wispr-flow/linux/x64/latest.json -o "$tmp/feed"
version=$(jq -er '.version | strings | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))' "$tmp/feed")
asset="WisprFlow-$version-x64.AppImage"
digest=$(jq -er --arg asset "$asset" 'select(.url == $asset) | .sha256 | strings | select(test("^[a-f0-9]{64}$"))' "$tmp/feed")
jq -er '.signature' "$tmp/feed" | base64 -d >"$tmp/signature"

# Ed25519 keys and signed message format from https://dl.wisprflow.com/linux/install.sh.
printf 'wispr-flow-linux-update-v1\narch=x64\nversion=%s\nurl=%s\nsha256=%s\n' \
    "$version" "$asset" "$digest" >"$tmp/message"
verify() {
    printf '%s\n' '-----BEGIN PUBLIC KEY-----' "$1" '-----END PUBLIC KEY-----' >"$tmp/key"
    openssl pkeyutl -verify -pubin -inkey "$tmp/key" -rawin -in "$tmp/message" -sigfile "$tmp/signature"
}
verify MCowBQYDK2VwAyEAwjuFOxA9xGRHOuuH22w4OECjO+KCW5vAssjJ3wVQ4d4= ||
    verify MCowBQYDK2VwAyEAdtOefxgGsjyKjjPtoy8G0bZ/rtAtOB5lkofYFblT4Lk=

current=$(sed -n 's/^  version = "\(.*\)";/\1/p' "$tmp/original")
if [[ -z "$current" || $(printf '%s\n' "$current" "$version" | sort -V | tail -1) != "$version" ]]; then
    echo "Refusing to replace Wispr Flow $current with $version." >&2
    exit 1
fi
hash=$(nix hash convert --hash-algo sha256 --to sri "$digest")
sed -E "s/^  version = \"[^\"]+\";/  version = \"$version\";/; s#^    hash = \"[^\"]+\";#    hash = \"$hash\";#" \
    "$tmp/original" >"$tmp/default.nix"
if cmp -s "$tmp/original" "$tmp/default.nix"; then
    echo "Wispr Flow $version is current."
    exit 0
fi

# Test the candidate against the pinned package set before changing the checkout.
printf 'Updating wispr-flow to version %s\n' "$version"
out=$(nix build --no-link --print-out-paths --impure --argstr recipe "$tmp/default.nix" --expr '
    { recipe }: (builtins.getFlake (toString ./.)).legacyPackages.x86_64-linux.callPackage (import recipe) {}
')
mkdir "$tmp/home"
env -i HOME="$tmp/home" PATH="$PATH" timeout 15 unshare --user --map-current-user --net \
    "$out/bin/wispr-flow" --quit-app
cmp "$recipe" "$tmp/original"
cp "$tmp/default.nix" "$recipe"
echo 'wispr-flow update complete.'
