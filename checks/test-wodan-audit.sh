#!/usr/bin/env bash
set -euo pipefail
audit=${1:-wodan-audit}
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export HOME=$root XDG_STATE_HOME="$root/state"
state=$XDG_STATE_HOME/wodan-audit
mkdir -p "$HOME/.agents/skills" "$HOME/imported" "$HOME/.config/autostart"
ln -s "$HOME/imported" "$HOME/.agents/skills/example"
echo original >"$HOME/imported/SKILL.md"
if "$audit" inventory; then exit 1; fi
if "$audit" accept "$(printf '%064d' 0)"; then exit 1; fi
"$audit" accept "$(sha256sum "$state/current" | cut -d' ' -f1)"
"$audit" inventory
echo changed >"$HOME/imported/SKILL.md"
touch "$HOME/.config/autostart/example.desktop"
if "$audit" inventory; then exit 1; fi
grep -q 'example/SKILL.md' "$state/changes.diff"
grep -q 'example.desktop' "$state/changes.diff"
echo 'Inventory detects skill changes and new autostart entries.'
