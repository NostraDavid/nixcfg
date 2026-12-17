#!/usr/bin/env bash
set -euo pipefail
set +x

action=$1
cache=$2
[[ "$cache" =~ ^[a-z][a-z0-9-]*$ ]] || {
    echo "Invalid cache name: $cache" >&2; exit 1
}
unset token
token="${CACHIX_AUTH_TOKEN:-}"
unset CACHIX_AUTH_TOKEN CACHIX_SIGNING_KEY
if [[ -z "$token" ]]; then
    config="${XDG_CONFIG_HOME:-$HOME/.config}/cachix/cachix.dhall"
    if [[ -f "$config" ]]; then
        # Cachix writes the Dhall string either after '=' or on the next line.
        token="$(awk '
            /(^|[[:space:]{,])authToken[[:space:]]*=/ {
                sub(/^.*authToken[[:space:]]*=[[:space:]]*/, "")
                if (!$0) getline
                if (match($0, /^[[:space:]]*"[^"]+"/)) {
                    sub(/^[[:space:]]*"/, "")
                    sub(/".*$/, "")
                    print
                }
                exit
            }
        ' "$config")"
    fi
fi
[[ -n "$token" ]] || {
    echo "Cachix auth token ontbreekt" >&2; exit 1
}
[[ "$token" =~ ^[A-Za-z0-9._~+/=-]+$ ]] || {
    echo "Ongeldig Cachix auth token" >&2; exit 1
}
api() {
    printf 'header = "Authorization: Bearer %s"\n' "$token" |
        curl -q --config - --silent --show-error --fail-with-body "$@"
}
base="https://app.cachix.org/api/v1/cache/$cache"
case "$action" in
pins)
    api "$base/pin" | jq -r 'if length == 0 then "No pins." else .[] | "\(.name)\t\(.keep | @json)\t\(.createdOn)" end'
    exit 0
    ;;
unpin)
    pin=$3
    [[ -n "$pin" && "$pin" != . && "$pin" != .. ]] || {
        echo "Invalid pin name" >&2; exit 1
    }
    api -X DELETE "$base/pin/$(printf '%s' "$pin" | jq -sRr @uri)"
    printf 'Unpinned %s from %s\n' "$pin" "$cache"
    exit 0
    ;;
clear) ;;
*) exit 2 ;;
esac

details="$(api "$base/details")"
[[ "$(jq -er '.name' <<<"$details")" == "$cache" ]] || {
    echo "Cachix cachenaam komt niet overeen" >&2; exit 1
}
signing_keys="$(jq -ceS '.publicSigningKeys' <<<"$details")"
paths="$(api "$base/contents" | jq -er 'if type == "array" then length else error("expected array") end')"
pins="$(api "$base/pin" | jq -er 'if type == "array" then length else error("expected array") end')"
printf '%s: %s paden, %s pins\n' "$cache" "$paths" "$pins"
if ((paths == 0 && pins == 0)); then
    echo "Cache is al leeg"
    exit 0
fi
[[ -t 0 ]] || {
    echo "Een terminal is vereist om de cache leeg te maken" >&2; exit 1
}
printf 'Typ %s om alle inhoud en pins te verwijderen: ' "$cache" >&2
IFS= read -r confirmation
[[ "$confirmation" == "$cache" ]] || {
    echo "Niet bevestigd; niets verwijderd" >&2; exit 1
}
api -X POST "$base/clear" >/dev/null
remaining_pins="$(api "$base/pin" | jq -er 'if type == "array" then length else error("expected array") end')"
if ((remaining_pins > 0)); then
    api -X POST "$base/pin/clear" >/dev/null
fi
paths="$(api "$base/contents" | jq -er 'if type == "array" then length else error("expected array") end')"
pins="$(api "$base/pin" | jq -er 'if type == "array" then length else error("expected array") end')"
details="$(api "$base/details")"
[[ "$(jq -er '.name' <<<"$details")" == "$cache" && "$(jq -ceS '.publicSigningKeys' <<<"$details")" == "$signing_keys" ]] || {
    echo "Cache of publieke signing key is veranderd" >&2
    exit 1
}
((paths == 0 && pins == 0)) || {
    echo "Cachix meldt nog $paths paden en $pins pins" >&2; exit 1
}
printf 'Cache %s is leeg; configuratie en signing key zijn behouden\n' "$cache"
