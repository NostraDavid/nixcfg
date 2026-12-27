#!/usr/bin/env bash
# Update only Shrinkray's universal wheel; dependencies follow nixpkgs.
set -euo pipefail

repo_root="$(git -C "$(dirname "$0")"/.. rev-parse --show-toplevel)"
pkg_file="${repo_root}/pkgs/shrinkray/default.nix"
metadata="$(curl -fsSL https://pypi.org/pypi/shrinkray/json)"
version="$(jq -er '.info.version' <<<"${metadata}")"
source_url="$(jq -er --arg file "shrinkray-$version-py3-none-any.whl" '
    first(.urls[] | select(.packagetype == "bdist_wheel" and .filename == $file and .yanked != true) | .url)
    // error("No active PyPI wheel for " + $file)
' <<<"${metadata}")"
source_hash="$(nix store prefetch-file --json "${source_url}" | jq -er '.hash')"
original_pkg="$(cat "${pkg_file}")"
updated_pkg="$(sed -E \
    -e '/pname = "shrinkray";/,/dependencies =/ s/version = "[^"]+";/version = "'"$version"'";/' \
    -e "/pname = \"shrinkray\";/,/dependencies =/ s#hash = \"[^\"]+\";#hash = \"${source_hash}\";#" "$pkg_file")"
if [[ ${NIXCFG_SKIP_UNCHANGED:-0} == 1 && $original_pkg == "$updated_pkg" ]]; then
    echo "Shrinkray $version source unchanged."
    exit 0
fi
restore() {
    printf '%s\n' "${original_pkg}" >"${pkg_file}"
}
trap restore ERR

printf 'Updating shrinkray to version %s\n' "${version}"
printf '%s\n' "$updated_pkg" >"${pkg_file}"
cd "${repo_root}"
nix build .#shrinkray --no-link
trap - ERR
echo 'shrinkray update complete.'
