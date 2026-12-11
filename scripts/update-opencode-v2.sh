#!/usr/bin/env bash
set -euo pipefail

repo_root=$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)
cd "$repo_root"
cli=pkgs/opencode-v2/default.nix
desktop=pkgs/opencode-v2-desktop/default.nix
version=''
dry_run=0
for argument in "$@"; do
    case "$argument" in
    --dry-run) dry_run=1 ;;
    -h | --help)
        echo 'Usage: scripts/update-opencode-v2.sh [2.x.y] [--dry-run]'
        exit 0
        ;;
    *)
        if [[ -n "$version" || "$argument" == -* ]]; then
            echo "Unexpected argument: $argument" >&2
            exit 2
        fi
        version="$argument"
        ;;
    esac
done
if [[ -z "$version" ]]; then
    release=$(curl -fsSL https://opencode.ai/update/api/latest/cli/npm)
    version=$(jq -er 'select(.metadata.package == "@opencode/cli") | .version | strings' <<<"$release") || {
        echo 'Unexpected OpenCode CLI release metadata' >&2
        exit 1
    }
fi
[[ "$version" =~ ^2\.[0-9]+\.[0-9]+$ ]] || {
    echo "Expected a stable OpenCode 2.x version, got: $version" >&2
    exit 1
}

# Both entry points use the same lock until validation or rollback finishes.
exec {lock_fd}<"${cli%/*}"
flock "$lock_fd"

temporary=$(mktemp -d)
restore_pins=0
cleanup() {
    if [[ "$restore_pins" == 1 ]]; then
        local restore_failed=0
        cp "$temporary/cli.original" "$cli" || restore_failed=1
        cp "$temporary/desktop.original" "$desktop" || restore_failed=1
        if [[ "$restore_failed" == 1 ]]; then
            echo "OpenCode rollback failed; original files are in $temporary" >&2
            exit 1
        fi
    fi
    rm -rf "$temporary"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
version_edit="s/^([[:blank:]]*version = )\"[^\"]+\";/\1\"$version\";/"
sed -E "$version_edit" "$cli" >"$temporary/cli.next"
sed -E "$version_edit" "$desktop" >"$temporary/desktop.next"
for system in x86_64-linux aarch64-linux aarch64-darwin x86_64-darwin; do
    target=$(sed -n "/$system = {/,/};/s/.*target = \"\([^\"]*\)\";.*/\1/p" "$cli")
    [[ "$target" =~ ^(linux|darwin)-(x64|arm64)(-baseline)?$ ]] || {
        echo "Invalid target for $system: $target" >&2
        exit 1
    }
    metadata=$(curl -fsSL "https://registry.npmjs.org/@opencode%2fcli-$target/$version")
    hash=$(jq -er --arg name "@opencode/cli-$target" --arg version "$version" \
        'select(.name == $name and .version == $version) | .dist.integrity | strings | select(test("^sha512-[A-Za-z0-9+/]{86}==$"))' <<<"$metadata") || {
            echo "Missing or invalid npm integrity metadata for $target at $version" >&2
            exit 1
        }
    sed -i "/$system = {/,/};/s#hash = \"[^\"]*\";#hash = \"$hash\";#" "$temporary/cli.next"
done

update_desktop_asset() {
    local system=$1 file=$2 hash range pinned_file pinned_hash
    range="/^[[:blank:]]*$system = [{]/,/^[[:blank:]]*[}];/"
    pinned_file=$(sed -n "$range"'s/^[[:blank:]]*file = "\([^"]*\)";$/\1/p' "$desktop")
    pinned_hash=$(sed -n "$range"'s/^[[:blank:]]*hash = "\([^"]*\)";$/\1/p' "$desktop")
    if [[ "$pinned_file" != "$file" || -z "$pinned_hash" || "$pinned_hash" == *$'\n'* ]]; then
        echo "Unexpected OpenCode desktop asset definition for $system" >&2
        return 1
    fi
    hash=$(nix store prefetch-file --json "https://opencode.ai/files/bin/$version/$file" |
        jq -er '.hash | strings | select(test("^sha256-[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$"))') || {
            echo "Could not prefetch a valid SHA256 for $file at $version" >&2
            return 1
        }
    sed -i -E "$range"'s#^([[:blank:]]*hash = )"[^"]*";$#\1"'"$hash"'";#' "$temporary/desktop.next"
}
update_desktop_asset x86_64-linux opencode-desktop-linux-x86_64.AppImage
update_desktop_asset aarch64-darwin opencode-desktop-mac-arm64.dmg

printf 'OpenCode CLI and desktop target version: %s\n' "$version"
if [[ "$dry_run" == 1 ]]; then
    echo 'Dry run: package definitions unchanged; no builds performed.'
    exit 0
fi
if cmp -s "$cli" "$temporary/cli.next" && cmp -s "$desktop" "$temporary/desktop.next"; then
    echo 'No changes detected, OpenCode v2 is already up to date.'
    exit 0
fi
cp "$cli" "$temporary/cli.original"
cp "$desktop" "$temporary/desktop.original"
restore_pins=1
cp "$temporary/cli.next" "$cli"
cp "$temporary/desktop.next" "$desktop"
nix build .#opencode-v2 .#opencode-v2-desktop --no-link --no-write-lock-file
nix eval --raw .#packages.aarch64-darwin.opencode-v2-desktop.drvPath --no-write-lock-file >/dev/null
restore_pins=0
echo 'OpenCode v2 update complete.'
