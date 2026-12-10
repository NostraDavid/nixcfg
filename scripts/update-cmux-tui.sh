#!/usr/bin/env bash
set -euo pipefail

repo_root="$(git -C "$(dirname "$0")"/.. rev-parse --show-toplevel)"
pkg_file="${repo_root}/pkgs/cmux-tui/default.nix"
manifest="$(curl -fsSL https://files.cmux.com/cmux-tui/latest/manifest.json)"
manifest="$(jq -ces 'if length == 1 then .[0] else error("Expected one cmux-tui manifest") end' <<<"$manifest")"
rev="$(jq -er '
    .commit | if type == "string" and test("\\A[0-9a-f]{40}\\z")
    then . else error("Invalid cmux-tui commit") end
' <<<"$manifest")"
release_date="$(jq -er '
    .builtAt
    | (capture("\\A(?<time>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(Z|(?<sign>[+-])(?<hours>[01][0-9]|2[0-3]):(?<minutes>[0-5][0-9]))\\z")
       // error("Invalid cmux-tui builtAt"))
    | (.time + "Z") as $local
    | ($local | fromdateiso8601) as $seconds
    | if ($seconds | todateiso8601) != $local then error("Invalid cmux-tui builtAt") else . end
    | (((.hours // "0") | tonumber) * 3600 + ((.minutes // "0") | tonumber) * 60) as $offset
    | ($seconds + (if .sign == "-" then $offset else -$offset end))
    | strftime("%Y-%m-%d")
' <<<"$manifest")"

edits=(
    -e "s/^  rev = \"[^\"]+\";/  rev = \"${rev}\";/"
    -e "s/^(    version = \"[^\"]*-unstable-)[^\"]+/\1${release_date}/"
)
for system in x86_64-linux aarch64-linux x86_64-darwin aarch64-darwin; do
    case "$system" in
    *-linux) target="${system%-linux}-unknown-linux-musl" ;;
    *-darwin) target="${system%-darwin}-apple-darwin" ;;
    esac
    digest="$(jq -er --arg name "cmux-tui-${target}" '
        .binaries[$name] | if type == "string" and test("\\A[0-9a-f]{64}\\z")
        then . else error("Missing or invalid SHA-256 for \($name)") end
    ' <<<"$manifest")"
    hash="$(nix hash convert --hash-algo sha256 --to sri "$digest")"
    edits+=(-e "/^    ${system} = \{/,/^    \};/ s#^      hash = \"[^\"]+\";#      hash = \"${hash}\";#")
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
sed -E "${edits[@]}" "$pkg_file" >"$tmp/updated"
if [[ ${NIXCFG_SKIP_UNCHANGED:-0} == 1 ]] && cmp -s "$tmp/updated" "$pkg_file"; then
    printf 'cmux-tui unstable-%s (%s) unchanged.\n' "$release_date" "$rev"
    exit 0
fi

cd "$repo_root"
cp "$pkg_file" "$tmp/original"
trap 'cp "$tmp/original" "$pkg_file"' ERR
cp "$tmp/updated" "$pkg_file"
printf 'Updating cmux-tui to unstable-%s (%s)\n' "$release_date" "$rev"
nix build .#cmux-tui --no-link
trap - ERR
echo 'cmux-tui update complete.'
