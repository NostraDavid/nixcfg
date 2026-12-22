#!/usr/bin/env bash
set -euo pipefail
umask 077
state="${XDG_STATE_HOME:-$HOME/.local/state}/wodan-audit"
mkdir -p "$state"
cd "$state"
mode=${1:?expected inventory, accept, integrity, malware or packages}
exec 9>"$mode.lock"
flock -n 9 || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

inventory() {
    local root
    for root in "$HOME"/{.agents/skills,.agents/skills/*,.codex/skills,.codex/skills/*,.codex/plugins/cache,.config/opencode/skills,.config/opencode/skills/*,.local/bin,.config/autostart,.config/systemd/user,.t3/tools,.cache/codex-runtimes/*/plugins,.codex/hooks.json,.codex/config.toml,.t3/userdata/settings.json,Desktop/*.AppImage}; do
        [[ -e "$root" ]] || continue
        find "$root" -type l -printf '%p -> %l\n'
        find -H "$root" -type f -print0 | xargs -0r sha256sum
    done | LC_ALL=C sort -u
}
case "$mode" in
inventory)
    inventory >"$tmp/current"
    mv "$tmp/current" current
    if [[ ! -s baseline ]]; then
        echo 'No baseline. Inspect current and run just security-accept with its SHA256.' >&2
        sha256sum current
        exit 1
    fi
    diff -u baseline current >changes.diff
    ;;
accept)
    [[ -s current && ${2:-} =~ ^[0-9a-f]{64}$ ]]
    cp current "$tmp/checked"
    echo "$2  $tmp/checked" | sha256sum -c -
    mv "$tmp/checked" baseline
    ;;
integrity)
    nix store verify --recursive --no-trust --max-jobs 2 /run/current-system "$HOME/.nix-profile" "/etc/profiles/per-user/$USER" >integrity.log 2>&1
    ;;
malware)
    mkdir -p db
    printf 'DatabaseDirectory %s/db\nDatabaseMirror database.clamav.net\n' "$state" >"$tmp/fresh.conf"
    freshclam --config-file="$tmp/fresh.conf" --stdout >freshclam.log 2>&1
    nix path-info -r /run/current-system "$HOME/.nix-profile" "/etc/profiles/per-user/$USER" >"$tmp/paths"
    for path in "$HOME"/{.codex/plugins/cache,.agents/skills/*,.codex/skills/*,.local/bin,.t3/tools,.vscode/extensions,.config/autostart,.config/systemd/user,.config/*/*/Extensions,.mozilla/firefox/*/extensions,Desktop/*.AppImage}; do
        if [[ -e "$path" ]]; then realpath "$path"; fi
    done >>"$tmp/paths"
    sort -u "$tmp/paths" >scan-paths
    clamscan --recursive --infected --database=db --file-list=scan-paths >malware.log 2>&1
    ;;
packages)
    target=${2:-/run/current-system}
    args=()
    if [[ $target == *.drv ]]; then args+=(--buildtime); fi
    sbomnix "${args[@]}" "$target" --cdx "$tmp/system.json" --csv "$tmp/system.csv" --spdx "$tmp/system.spdx.json" >sbom.log 2>&1
    grype "sbom:$tmp/system.json" -o json >"$tmp/matches.json"
    jq -r '.matches[] | select(.vulnerability.severity=="Critical" or .vulnerability.severity=="High") | [.vulnerability.severity,.artifact.name,.artifact.version,.vulnerability.id] | @tsv' "$tmp/matches.json" | sort -u >"$tmp/high.tsv"
    mv "$tmp/matches.json" "$tmp/high.tsv" .
    wc -l high.tsv
    ;;
*) exit 2 ;;
esac
date -u >"$mode.success"
