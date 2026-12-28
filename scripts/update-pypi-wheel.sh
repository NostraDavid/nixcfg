#!/usr/bin/env bash
set -euo pipefail

repo_root="$(git -C "$(dirname "$0")"/.. rev-parse --show-toplevel)"
cd "$repo_root"
package="$(basename "$0" .sh)"
package="${package#update-}"
recipe="pkgs/$package/default.nix"
case "$package" in
nagini)
    systems=(any)
    # Leave Nagini's independent mypy pin alone.
    version_range='/pname = "nagini";/,/dependencies =/'
    ;;
polars-cli)
    systems=(x86_64-linux aarch64-linux x86_64-darwin aarch64-darwin)
    version_range=''
    ;;
*) exit 2 ;;
esac

release="$(curl -fsSL "https://pypi.org/pypi/$package/json")"
version="$(jq -er '.info.version | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))' <<<"$release")"
edits=(-e "$version_range s/version = \"[^\"]+\";/version = \"$version\";/")
for system in "${systems[@]}"; do
    case "$system" in
    any) tag=any ;;
    *-linux) tag="manylinux_2_17_${system%-linux}.manylinux2014_${system%-linux}" ;;
    x86_64-darwin) tag=macosx_10_14_x86_64 ;;
    aarch64-darwin) tag=macosx_11_0_arm64 ;;
    esac
    file="${package//-/_}-$version-py3-none-$tag.whl"
    wheel="$(jq -ec --arg file "$file" '
        first(.urls[] | select(.packagetype == "bdist_wheel" and .filename == $file and .yanked != true))
        // error("No active PyPI wheel for " + $file)
    ' <<<"$release")"
    digest="$(jq -er '.digests.sha256 | select(test("^[a-f0-9]{64}$"))' <<<"$wheel")"
    hash="$(nix hash convert --hash-algo sha256 --to sri "$digest")"
    if [[ $system == any ]]; then
        range="$version_range"
    else
        url="$(jq -er '.url' <<<"$wheel")"
        [[ ${url%/*} =~ ^https://files\.pythonhosted\.org/packages/[a-f0-9/]+$ && ${url##*/} == "$file" ]] || {
            echo "Unexpected PyPI URL for $file" >&2
            exit 1
        }
        range="/^    $system = \{/,/^    \};/"
        edits+=(-e "$range s#url = \"[^\"]+\";#url = \"$url\";#")
    fi
    edits+=(-e "$range s#hash = \"[^\"]+\";#hash = \"$hash\";#")
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
sed -E "${edits[@]}" "$recipe" >"$tmp/updated"
if [[ ${NIXCFG_SKIP_UNCHANGED:-0} == 1 ]] && cmp -s "$tmp/updated" "$recipe"; then
    echo "$package $version wheels unchanged."
    exit 0
fi
cp "$recipe" "$tmp/original"
trap 'cp "$tmp/original" "$recipe"' ERR
cp "$tmp/updated" "$recipe"
nix build ".#$package" --no-link
trap - ERR
echo "$package update complete."
