#!/usr/bin/env bash
set -euo pipefail

# Agent tools may omit the desktop session's runtime directory.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$UID}"

model="${PIPER_MODEL:-${XDG_DATA_HOME:-$HOME/.local/share}/piper-voices/nl_NL-pim-medium.onnx}"
config="${PIPER_CONFIG:-$model.json}"
if [[ ! -r "$model" ]]; then
    cat >&2 <<EOF
say-piper-tts: Piper-model ontbreekt: $model
Plaats nl_NL-pim-medium.onnx en het bijbehorende .onnx.json-bestand daar,
of stel PIPER_MODEL in op een ander Piper-modelbestand.
EOF
    exit 1
fi
if [[ ! -r "$config" ]]; then
    printf 'say-piper-tts: Piper-configuratie ontbreekt: %s\n' "$config" >&2
    exit 1
fi

output_file=$(mktemp "${TMPDIR:-/tmp}/say-piper-tts.XXXXXX")
trap 'rm -f "$output_file"' EXIT

pronunciation_fixes() {
    sed -f "${XDG_CONFIG_HOME:-$HOME/.config}/say/piper.sed"
}

piper_args=(--model "$model" --config "$config" --output-file "$output_file" --volume "${SAY_PIPER_VOLUME:-1.0}")
if (($# > 0)); then
    printf '%s\n' "$*" | pronunciation_fixes | piper "${piper_args[@]}"
else
    pronunciation_fixes | piper "${piper_args[@]}"
fi

if [[ -n "${SAY_PIPER_TTS_PLAYER:-}" ]]; then
    "$SAY_PIPER_TTS_PLAYER" "$output_file"
elif command -v afplay >/dev/null 2>&1; then
    afplay "$output_file"
elif command -v pw-play >/dev/null 2>&1 && pw-play "$output_file" 2>/dev/null; then
    :
elif command -v ffplay >/dev/null 2>&1; then
    ffplay -nodisp -autoexit -loglevel error "$output_file"
else
    printf 'say-piper-tts: geen audio-player gevonden (afplay, pw-play of ffplay).\n' >&2
    exit 1
fi
