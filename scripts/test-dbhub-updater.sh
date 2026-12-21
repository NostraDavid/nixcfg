#!/usr/bin/env bash
set -euo pipefail

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
repo_root="$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

export TEST_ROOT="$test_root" TEST_REPO="$test_root/repo"
recipe=pkgs/dbhub/pins.json
mkdir -p "$TEST_REPO/pkgs/dbhub" "$TEST_REPO/scripts" "$test_root/bin" "$test_root/snapshot/pkgs/dbhub"
git init -q "$TEST_REPO"
cp "$repo_root/scripts/update-dbhub.sh" "$TEST_REPO/scripts/"
cp "$repo_root/pkgs/dbhub/default.nix" "$TEST_REPO/pkgs/dbhub/"
printf '{ outputs = { self }: {}; }\n' >"$TEST_REPO/flake.nix"
printf '{"nodes":{"root":{}},"root":"root","version":7}\n' >"$TEST_REPO/flake.lock"

# Distinct 32-byte digests encoded as SHA-256 SRI strings.
hash() { printf 'sha256-%s%042d=' "$1" 0; }
export TEST_NPM_HASH TEST_BUNDLE_HASH
TEST_NPM_HASH="$(hash C)"
TEST_BUNDLE_HASH="$(hash D)"
write_pins() {
    jq -n --arg v "$1" --arg npm "$2" --arg bundle "$3" \
        '{version: $v, npmHash: $npm, bundleHash: $bundle}'
}
write_pins 2.1.1 "$(hash A)" "$(hash B)" >"$test_root/old.json"
write_pins 2.1.2 "$TEST_NPM_HASH" "$TEST_BUNDLE_HASH" >"$test_root/updated.json"

cat >"$test_root/bin/mock" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

recipe=pkgs/dbhub/pins.json
fail() {
    printf '%s: %s\n' "${0##*/}" "$*" | tee -a "$TEST_ROOT/mock-errors" >&2
    exit 99
}
has_arg() {
    local expected="$1" arg
    shift
    for arg; do
        if [[ "$arg" == "$expected" ]]; then return 0; fi
    done
    return 1
}
log() { printf '%s\n' "$*" >>"$TEST_ROOT/calls"; }

cmp -s "$TEST_ROOT/before.json" "$TEST_REPO/$recipe" ||
    fail "original recipe changed before verification: $*"

case "${0##*/}" in
    gh)
        [[ "$*" == "api repos/bytebase/dbhub/releases" ]] || fail "unexpected API request: $*"
        log release
        jq -n '[ "2.1.2", "2.1.10" ] | map({
            draft:false, prerelease:false, tag_name:("v"+.),
            assets:[{name:("dbhub-"+.+".mcpb")}]
        })'
        exit 0
        ;;
    curl)
        case "${!#}" in
            https://registry.npmjs.org/@bytebase/dbhub/-/dbhub-2.1.10.tgz)
                log unpublished
                echo "${TEST_HTTP_STATUS:-404}" ;;
            https://registry.npmjs.org/@bytebase/dbhub/-/dbhub-2.1.2.tgz)
                log published
                echo 200 ;;
            https://github.com/bytebase/dbhub/releases/download/v2.1.2/dbhub-2.1.2.mcpb)
                log available
                echo "${TEST_BUNDLE_STATUS:-200}" ;;
            *) fail "unexpected npm probe: $*" ;;
        esac
        exit 0
        ;;
    nix) ;;
    *) fail "unexpected network command: $*" ;;
esac

case "${1:-} ${2:-}" in
    'eval --impure')
        has_arg builtins.currentSystem "$@" || fail "unexpected system lookup: $*"
        echo "${TEST_SYSTEM:-x86_64-linux}"
        exit 0
        ;;
    'flake prefetch')
        [[ "$(pwd -P)" == "$(cd "$TEST_REPO" && pwd -P)" ]] &&
            has_arg . "$@" && has_arg --json "$@" ||
            fail "unexpected prefetch request: $*"
        log prefetch
        jq -n --arg path "$TEST_ROOT/snapshot" '{storePath: $path}'
        exit 0
        ;;
    'store prefetch-file')
        has_arg --json "$@" && ! has_arg --unpack "$@" || fail "expected a flat archive hash: $*"
        case "${!#}" in
            https://registry.npmjs.org/@bytebase/dbhub/-/dbhub-2.1.2.tgz)
                archive=npm
                digest="$TEST_NPM_HASH"
                ;;
            https://github.com/bytebase/dbhub/releases/download/v2.1.2/dbhub-2.1.2.mcpb)
                archive=bundle
                digest="$TEST_BUNDLE_HASH"
                ;;
            *) fail "unexpected archive URL: $*" ;;
        esac
        log "$archive"
        if [[ "${TEST_FAIL_PHASE:-}" == "$archive" ]]; then exit 1; fi
        if [[ "${TEST_FAIL_PHASE:-}" == invalid-hash ]]; then digest=invalid; fi
        printf '{"hash":"%s"}\n' "$digest"
        exit 0
        ;;
esac

[[ "${1:-}" == build ]] || fail "unexpected Nix command: $*"
nix_args=("$@")
target=
expr=
candidate_arg=
system_arg=
ticket=
while (($#)); do
    case "$1" in
        path:*#*) target="$1" ;;
        --expr) expr="$2"; shift ;;
        --argstr)
            case "$2" in
                candidate) candidate_arg="$3" ;;
                system) system_arg="$3" ;;
                ticket) ticket="$3" ;;
                *) fail "unexpected Nix argument: $2" ;;
            esac
            shift 2
            ;;
    esac
    shift
done
set -- "${nix_args[@]}"

phase=build
if [[ -n "$expr" ]]; then
    [[ -z "$target" && "$candidate_arg" == path:* && "$ticket" =~ ^[[:alnum:]_.-]+$ ]] &&
        has_arg --impure "$@" || fail "invalid fresh build arguments: $*"
    [[ "$expr" == *'.packages.${system}.dbhub.overrideAttrs'* ]] &&
        grep -Eq 'allowSubstitutes[[:space:]]*=[[:space:]]*false[[:space:]]*;' <<<"$expr" &&
        grep -Eq '=[[:space:]]*ticket[[:space:]]*;' <<<"$expr" ||
        fail "fresh build did not apply the ticket to the platform package with substitutes disabled"
    phase=fresh
    target="$candidate_arg#packages.$system_arg.dbhub"
fi

candidate="${target#path:}"
candidate="${candidate%%#*}"
[[ -f "$candidate/$recipe" && ! "$candidate/$recipe" -ef "$TEST_REPO/$recipe" ]] ||
    fail "expected a separate candidate recipe: $target"
[[ -f "$candidate/from-snapshot" ]] || fail "expected the evaluated flake snapshot: $target"
case "${target#*#}" in
    packages.x86_64-linux.dbhub) system=x86_64-linux ;;
    packages.aarch64-darwin.dbhub) system=aarch64-darwin ;;
    *) fail "unexpected package target: $target" ;;
esac

[[ "$system" == "${NIX_SYSTEM:-${TEST_SYSTEM:-x86_64-linux}}" ]] ||
    fail "attempted a foreign build: $target"
has_arg --no-link "$@" && has_arg --no-write-lock-file "$@" &&
    { has_arg -L "$@" || has_arg --print-build-logs "$@"; } ||
    fail "missing full build flags: $*"
cmp -s "$TEST_ROOT/updated.json" "$candidate/$recipe" ||
    fail "full build did not use the complete candidate pins: $target"
if [[ "$phase" == fresh ]]; then
    grep -qxF "build $system" "$TEST_ROOT/calls" || fail "fresh build preceded the ordinary build: $target"
    if grep -qxF "$system $ticket" "$TEST_ROOT/tickets"; then
        fail "fresh build reused the ticket for $system: $ticket"
    fi
    printf '%s %s\n' "$system" "$ticket" >>"$TEST_ROOT/tickets"
fi
log "$phase $system"
if [[ "$phase" == "${TEST_FAIL_PHASE:-}" ]]; then
    echo "error: a '$system' builder is required but unavailable" >&2
    exit 1
fi
if [[ "${TEST_FAIL_PHASE:-}" == install-check ]]; then exit 0; fi
# Simulate a cache hit unless the ordinary build explicitly runs the check.
if [[ "$phase" == fresh || "${TEST_CACHE_HIT:-1}" == 0 ]]; then
    echo 'dbhub> DBHub MCP initializes and executes SQL using an in-memory database.' >&2
fi
EOF
chmod +x "$test_root/bin/mock"
for command in gh nix curl wget; do
    ln -s mock "$test_root/bin/$command"
done
export PATH="$test_root/bin:$PATH"
unset NIXCFG_CURRENT_VERSION NIXCFG_SKIP_UNCHANGED TEST_FAIL_PHASE NIX_SYSTEM TEST_SYSTEM TEST_CACHE_HIT
cd "$TEST_REPO"
cp flake.nix flake.lock "$test_root/snapshot/"
cp pkgs/dbhub/default.nix "$test_root/snapshot/pkgs/dbhub/"
touch "$test_root/snapshot/from-snapshot"
: >"$test_root/tickets"

run_updater() {
    local description="$1" outcome="$2" before="$3" status=0
    shift 3
    cp "$test_root/$before.json" "$recipe"
    cp "$recipe" "$test_root/before.json"
    cp "$recipe" "$test_root/snapshot/$recipe"
    : >"$test_root/calls"
    : >"$test_root/mock-errors"
    (cd scripts && "$@") >"$test_root/output" 2>"$test_root/stderr" || status=$?
    if [[ -s "$test_root/mock-errors" ||
        ("$outcome" != fail && "$status" != 0) ||
        ("$outcome" == fail && "$status" == 0) ]]; then
        printf '%s: unexpected updater result (exit %s)\n' "$description" "$status" >&2
        cat "$test_root/output" "$test_root/stderr" "$test_root/mock-errors" >&2
        exit 1
    fi
    if [[ "$outcome" != pass ]] && ! cmp -s "$test_root/before.json" "$recipe"; then
        printf '%s: original recipe changed\n' "$description" >&2
        diff -u "$test_root/before.json" "$recipe" >&2
        exit 1
    fi
}

updater=(bash "$TEST_REPO/scripts/update-dbhub.sh")
run_updater latest-version unchanged old "${updater[@]}" --latest-version
cmp <(printf '2.1.2\n') "$test_root/output"
diff -u <(printf "%s\n" release unpublished published available) "$test_root/calls"
run_updater missing-bundle unchanged old env TEST_BUNDLE_STATUS=404 "${updater[@]}" --latest-version
cmp <(printf "2.1.1\n") "$test_root/output"
run_updater bundle-error fail old env TEST_BUNDLE_STATUS=503 "${updater[@]}" --latest-version
write_pins 3.0.0 "$(hash A)" "$(hash B)" >"$test_root/newer.json"
run_updater no-downgrade unchanged newer "${updater[@]}"
cmp <(printf "release\n") "$test_root/calls"
run_updater registry-error fail old env TEST_HTTP_STATUS=503 "${updater[@]}" --latest-version

run_updater linux-only pass old env NIXCFG_SKIP_UNCHANGED=1 NIXCFG_CURRENT_VERSION=2.1.2 "${updater[@]}"
cmp "$test_root/updated.json" "$recipe"
diff -u <(printf '%s\n' release unpublished published available prefetch npm bundle 'build x86_64-linux' 'fresh x86_64-linux') "$test_root/calls"
run_updater skip-recipe-version unchanged updated env NIXCFG_SKIP_UNCHANGED=1 NIXCFG_CURRENT_VERSION=2.1.1 "${updater[@]}"

run_updater darwin-only pass old env TEST_SYSTEM=aarch64-darwin "${updater[@]}"
cmp "$test_root/updated.json" "$recipe"
diff -u <(printf '%s\n' release unpublished published available prefetch npm bundle 'build aarch64-darwin' 'fresh aarch64-darwin') "$test_root/calls"

run_updater remote-darwin pass old env NIX_SYSTEM=aarch64-darwin TEST_CACHE_HIT=0 "${updater[@]}"
cmp "$test_root/updated.json" "$recipe"
diff -u <(printf '%s\n' release unpublished published available prefetch npm bundle 'build aarch64-darwin') "$test_root/calls"

for phase in npm bundle invalid-hash; do
    run_updater "$phase failed" fail old env TEST_FAIL_PHASE="$phase" "${updater[@]}"
    grep -qxF "${phase/invalid-hash/npm}" "$test_root/calls"
done
for system in x86_64-linux aarch64-darwin; do
    for phase in build fresh install-check; do
        run_updater "$system $phase unavailable" fail old env NIX_SYSTEM="$system" TEST_FAIL_PHASE="$phase" "${updater[@]}"
        grep -qxF "${phase/install-check/fresh} $system" "$test_root/calls"
    done
done
run_updater unsupported fail old env NIX_SYSTEM=unsupported "${updater[@]}"
echo 'DBHub verifies both prebuilt archives and runs the MCP check on the selected platform.'
