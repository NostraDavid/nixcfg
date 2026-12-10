#!/usr/bin/env bash
set -euo pipefail

if (($# > 1)) || [[ $# == 1 && $1 != --latest-version ]]; then
    printf 'Usage: %s [--latest-version]\n' "$0" >&2
    exit 2
fi

tag="$(gh api repos/bytebase/dbhub/releases/latest --jq .tag_name)"
if [[ ! $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'DBHub: unexpected stable release tag %s\n' "$tag" >&2
    exit 1
fi
version="${tag#v}"
if [[ ${1:-} == --latest-version ]]; then
    printf '%s\n' "$version"
    exit 0
fi

repo_root="$(git -C "$(dirname "$0")"/.. rev-parse --show-toplevel)"
cd "$repo_root"
pkg_file="pkgs/dbhub/default.nix"
current_version="$(sed -nE 's/^[ ]+version = "([^"]+)";$/\1/p' "$pkg_file")"
if [[ $version == "$current_version" ]]; then
    printf 'DBHub %s is current; no package update needed.\n' "$version"
    exit 0
fi

systems=(x86_64-linux aarch64-darwin)
build=(nix build --no-link --no-write-lock-file)
fake="sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
sri_pattern='sha256-[A-Za-z0-9+/]{43}='
tmp="$(mktemp -d)"
pending=''
cleanup() {
    if [[ -n $pending ]]; then rm -f -- "$pending"; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT

# Copy the evaluated flake, including already-updated inputs, but not Git state.
snapshot="$(nix flake metadata --json --no-write-lock-file . | jq -er '.path')"
mkdir "$tmp/flake"
cp -R "$snapshot/." "$tmp/flake/"
chmod -R u+w "$tmp/flake"
candidate="$tmp/flake/$pkg_file"
cp "$candidate" "$tmp/original"
cmp -s "$tmp/original" "$pkg_file" || {
    echo 'DBHub: recipe does not match the evaluated checkout; nothing changed.' >&2
    exit 1
}

source_url="https://codeload.github.com/bytebase/dbhub/tar.gz/refs/tags/$tag"
source_hash="$(nix store prefetch-file --unpack --json "$source_url" | jq -er '.hash')"
[[ $source_hash =~ ^$sri_pattern$ ]]
sed -E \
    -e "s#^([ ]+version = )\"[^\" ]+\";#\1\"${version}\";#" \
    -e "s#^([ ]+hash = )\"${sri_pattern}\";#\1\"${source_hash}\";#" \
    -e "s#^([ ]+(x86_64-linux|aarch64-darwin) = )\"${sri_pattern}\";#\1\"${fake}\";#" \
    "$tmp/original" >"$candidate"
if [[ $(grep -Fc "\"$fake\"" "$candidate") != 2 ]] ||
    ! grep -Fq "version = \"$version\";" "$candidate" ||
    ! grep -Fq "hash = \"$source_hash\";" "$candidate"; then
    echo 'DBHub: package layout changed; could not prepare the update.' >&2
    exit 1
fi

fresh_install_check() {
    local system="$1"
    # Force execution after a cache hit without imposing byte-for-byte reproducibility.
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

for system in "${systems[@]}"; do
    target="path:$tmp/flake#packages.$system.dbhub"
    log="$tmp/$system-deps.log"
    printf 'DBHub %s: calculating pnpm dependency hash.\n' "$system"
    if "${build[@]}" "$target.pnpmDeps" >"$log" 2>&1 ||
        ! grep -Eq 'hash mismatch in fixed-output derivation .*dbhub-pnpm-deps' "$log"; then
        cat "$log" >&2
        printf 'DBHub %s: dependency build not verified; check that a compatible builder is available.\n' "$system" >&2
        exit 1
    fi
    digest="$(sed -nE "s/^[[:space:]>]*got:[[:space:]]+(${sri_pattern})[[:space:]]*$/\1/p" "$log")"
    if [[ ! $digest =~ ^$sri_pattern$ || $digest == "$fake" ]]; then
        cat "$log" >&2
        printf 'DBHub %s: could not read one dependency hash.\n' "$system" >&2
        exit 1
    fi
    sed -E "s#^([ ]+${system} = )\"${fake}\";#\1\"${digest}\";#" "$candidate" >"$tmp/updated"
    mv "$tmp/updated" "$candidate"
done

for system in "${systems[@]}"; do
    target="path:$tmp/flake#packages.$system.dbhub"
    log="$tmp/$system-build.log"
    checked='DBHub MCP initializes and executes SQL using an in-memory database.'
    printf 'DBHub %s: verifying build and MCP install check.\n' "$system"
    # A cached output is not evidence that the builder and install check work.
    if "${build[@]}" -L "$target" 2>&1 | tee "$log"; then
        if grep -Fq "$checked" "$log" ||
            { fresh_install_check "$system" 2>&1 | tee "$log" && grep -Fq "$checked" "$log"; }; then
            continue
        fi
    fi
    printf 'DBHub %s: build or MCP install check not verified; no package update was applied.\n' "$system" >&2
    exit 1
done

pending="$(mktemp "pkgs/dbhub/.update.XXXXXX")"
install -m 0644 "$candidate" "$pending"
if ! cmp -s "$tmp/original" "$pkg_file" ||
    ! cmp -s "$tmp/flake/flake.nix" flake.nix ||
    ! cmp -s "$tmp/flake/flake.lock" flake.lock; then
    echo 'DBHub: recipe or flake changed during verification; no package update was applied.' >&2
    exit 1
fi
mv "$pending" "$pkg_file"
pending=''
printf 'DBHub %s updated after both platform builds passed.\n' "$version"
