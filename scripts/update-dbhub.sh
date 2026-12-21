#!/usr/bin/env bash
set -euo pipefail

if (($# > 1)) || [[ $# == 1 && $1 != --latest-version ]]; then
    printf 'Usage: %s [--latest-version]\n' "$0" >&2
    exit 2
fi

repo_root="$(git -C "$(dirname "$0")"/.. rev-parse --show-toplevel)"
cd "$repo_root"
pkg_file="pkgs/dbhub/pins.json"
current_version="$(jq -er .version "$pkg_file")"

# GitHub and npm publish independently. Both archives must exist for one version.
candidates="$(gh api repos/bytebase/dbhub/releases | jq -er --arg current "$current_version" '
    [ .[] | select(.draft == false and .prerelease == false)
      | .tag_name as $tag
      | select($tag | test("^v[0-9]+[.][0-9]+[.][0-9]+$"))
      | $tag[1:] as $v
      | select(any(.assets[]; .name == "dbhub-\($v).mcpb"))
      | $v ] + [$current]
    | sort_by(split(".") | map(tonumber)) | reverse[]
')"
while IFS= read -r version; do
    # The verified pin is the floor, even if an upstream release disappears.
    if [[ $version == "$current_version" ]]; then break; fi
    npm_url="https://registry.npmjs.org/@bytebase/dbhub/-/dbhub-$version.tgz"
    bundle_url="https://github.com/bytebase/dbhub/releases/download/v$version/dbhub-$version.mcpb"
    for url in "$npm_url" "$bundle_url"; do
        status="$(curl -sSIL -o /dev/null -w "%{http_code}" "$url")"
        case "$status" in
        200) ;;
        404) continue 2 ;;
        *)
            printf "DBHub: %s returned HTTP %s\n" "$url" "$status" >&2
            exit 1
            ;;
        esac
    done
    break
done <<<"$candidates"
if [[ ${1:-} == --latest-version ]]; then
    printf '%s\n' "$version"
    exit 0
fi

system="${NIX_SYSTEM:-$(nix eval --impure --raw --expr builtins.currentSystem)}"
case "$system" in
x86_64-linux | aarch64-darwin) ;;
*)
    printf 'DBHub: unsupported system %s\n' "$system" >&2
    exit 1
    ;;
esac
if [[ $version == "$current_version" ]]; then
    printf 'DBHub %s: %s is current; no package update needed.\n' "$system" "$version"
    exit 0
fi

build=(nix build --no-link --no-write-lock-file)
tmp="$(mktemp -d)"
pending=''
cleanup() {
    if [[ -n $pending ]]; then rm -f -- "$pending"; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT

# Copy the evaluated flake, including already-updated inputs, but not Git state.
snapshot="$(nix flake prefetch --json . | jq -er '.storePath')"
mkdir "$tmp/flake"
cp -R "$snapshot/." "$tmp/flake/"
chmod -R u+w "$tmp/flake"
candidate="$tmp/flake/$pkg_file"
cp "$candidate" "$tmp/original"
cmp -s "$tmp/original" "$pkg_file" || {
    echo 'DBHub: pins do not match the evaluated checkout; nothing changed.' >&2
    exit 1
}

prefetch() {
    nix store prefetch-file --json "$1" | jq -er '.hash | select(test("^sha256-[A-Za-z0-9+/]{43}=$"))'
}
npm_hash="$(prefetch "$npm_url")"
bundle_hash="$(prefetch "$bundle_url")"
jq -n --arg version "$version" --arg npmHash "$npm_hash" --arg bundleHash "$bundle_hash" \
    '{version: $version, npmHash: $npmHash, bundleHash: $bundleHash}' >"$candidate"

fresh_install_check() {
    # Force execution after a cache hit without imposing byte-for-byte reproducibility.
    # shellcheck disable=SC2016 # Nix interpolates the system attribute.
    "${build[@]}" -L --impure --expr '
        { candidate, system, ticket }:
        let flake = builtins.getFlake candidate;
        in flake.packages.${system}.dbhub.overrideAttrs (_: {
          allowSubstitutes = false;
          NIXCFG_DBHUB_CHECK_TICKET = ticket;
        })
    ' \
        --argstr candidate "path:$tmp/flake" \
        --argstr system "$system" \
        --argstr ticket "${tmp##*/}"
}

target="path:$tmp/flake#packages.$system.dbhub"
log="$tmp/build.log"
checked='DBHub MCP initializes and executes SQL using an in-memory database.'
printf 'DBHub %s: verifying build and MCP install check.\n' "$system"
verify_build() {
    "${build[@]}" -L "$target" 2>&1 | tee "$log" || return 1
    # A cached output is not evidence that the install check ran.
    if ! grep -Fq "$checked" "$log"; then
        fresh_install_check 2>&1 | tee "$log" || return 1
        grep -Fq "$checked" "$log"
    fi
}
if ! verify_build; then
    printf 'DBHub %s: build or MCP install check not verified; no package update was applied.\n' "$system" >&2
    exit 1
fi

pending="$(mktemp "pkgs/dbhub/.update.XXXXXX")"
install -m 0644 "$candidate" "$pending"
if ! cmp -s "$tmp/original" "$pkg_file" ||
    ! cmp -s "$tmp/flake/pkgs/dbhub/default.nix" pkgs/dbhub/default.nix ||
    ! cmp -s "$tmp/flake/flake.nix" flake.nix ||
    ! cmp -s "$tmp/flake/flake.lock" flake.lock; then
    echo 'DBHub: recipe or flake changed during verification; no package update was applied.' >&2
    exit 1
fi
mv "$pending" "$pkg_file"
pending=''
printf 'DBHub %s: updated to %s after the build and MCP check passed.\n' "$system" "$version"
