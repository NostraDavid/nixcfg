#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)"
cd "$repo_root"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
export TEST_ROOT="$tmp"
cat >"$tmp/bin/nix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
'eval --json .#lib.cachePackageNames.x86_64-linux')
    echo '["first","espeak-ng","test-image","proxmox-lab","headlamp-identity","paperclip"]'
    ;;
'build --no-link --print-out-paths .#first .#espeak-ng')
    printf '/nix/store/first\n'
    if [[ "${TEST_BUILD_FAILURE:-0}" == 1 ]]; then
        echo 'Mock build failed' >&2
        exit 17
    fi
    printf '/nix/store/espeak-ng\n'
    ;;
*)
    echo "Unexpected nix arguments: $*" >&2
    exit 99
    ;;
esac
EOF
cat >"$tmp/bin/cachix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == 'push thaumatorium' ]]
cat >"$TEST_ROOT/pushed"
EOF
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
export NIX_SYSTEM=x86_64-linux GITHUB_TOKEN=mock
TEST_BUILD_FAILURE=0 just --set default_host wodan cachix-push-all
[[ "$(cat "$tmp/pushed")" == $'/nix/store/first\n/nix/store/espeak-ng' ]]
rm "$tmp/pushed"
if TEST_BUILD_FAILURE=1 just --set default_host wodan cachix-push-all >"$tmp/output" 2>&1; then
    echo 'Expected failed build to stop the upload' >&2
    exit 1
fi
grep -Fxq 'Mock build failed' "$tmp/output"
[[ ! -e "$tmp/pushed" ]]
echo 'Wodan uses generic cache targets and uploads build outputs only after successful builds.'
