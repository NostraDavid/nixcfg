#!/usr/bin/env bash
# Only flake network operations need the GitHub credential. A fresh pipe per
# invocation keeps the value out of argv, NIX_CONFIG and unrelated processes.
export -n GITHUB_TOKEN GH_TOKEN

github_nix() (
    set +x
    local token fd
    token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
    unset GITHUB_TOKEN GH_TOKEN LD_LIBRARY_PATH NIX_LD_LIBRARY_PATH LD_PRELOAD
    if [[ -z "$token" ]]; then
        token="$(gh auth token --hostname github.com 2>/dev/null)" || token=''
    fi
    if [[ -n "$token" ]]; then
        [[ "$token" =~ ^[a-zA-Z0-9._~+/=-]+$ ]] || {
            echo 'Invalid GitHub token' >&2
            exit 1
        }
        exec {fd}< <(printf 'extra-access-tokens = github.com=%s\n' "$token")
        export NIX_CONFIG="${NIX_CONFIG:-}"$'\n'"include /dev/fd/$fd"
    fi
    unset token
    exec nix "$@"
)
