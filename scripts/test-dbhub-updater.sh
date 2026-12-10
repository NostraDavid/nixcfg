#!/usr/bin/env bash
set -euo pipefail

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
repo_root="$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

export TEST_ROOT="$test_root" TEST_REPO="$test_root/repo"
recipe=pkgs/dbhub/default.nix
mkdir -p "$TEST_REPO/pkgs/dbhub" "$TEST_REPO/scripts" "$test_root/bin" "$test_root/snapshot/pkgs/dbhub"
git init -q "$TEST_REPO"
cp "$repo_root/scripts/update-dbhub.sh" "$TEST_REPO/scripts/"
printf '{ outputs = { self }: {}; }\n' >"$TEST_REPO/flake.nix"
printf '{"nodes":{"root":{}},"root":"root","version":7}\n' >"$TEST_REPO/flake.lock"

# Distinct 32-byte digests encoded as SHA-256 SRI strings.
hash() { printf 'sha256-%s%042d=' "$1" 0; }
export TEST_SOURCE_HASH TEST_LINUX_HASH TEST_DARWIN_HASH
TEST_SOURCE_HASH="$(hash D)"
TEST_LINUX_HASH="$(hash E)"
TEST_DARWIN_HASH="$(hash F)"

write_recipe() {
    cat <<EOF
{ fetchFromGitHub, fetchPnpmDeps, stdenvNoCC }: let
  pnpmDepsHashes = {
    x86_64-linux = "$3";
    aarch64-darwin = "$4";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "dbhub";
  version = "$1";

  src = fetchFromGitHub {
    owner = "bytebase";
    repo = "dbhub";
    tag = "v\${finalAttrs.version}";
    hash = "$2";
  };
  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    fetcherVersion = 4;
    hash = pnpmDepsHashes.\${stdenvNoCC.hostPlatform.system} or pnpmDepsHashes.x86_64-linux;
  };
  # Preserve local recipe changes.
  doInstallCheck = true;
})
EOF
}

write_recipe 2.1.1 "$(hash A)" "$(hash B)" "$(hash C)" >"$test_root/old.nix"
write_recipe 2.1.2 "$(hash A)" "$(hash B)" "$(hash C)" >"$test_root/current.nix"
write_recipe 2.1.2 "$TEST_SOURCE_HASH" "$TEST_LINUX_HASH" "$TEST_DARWIN_HASH" >"$test_root/updated.nix"

cat >"$test_root/bin/mock" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

recipe=pkgs/dbhub/default.nix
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

cmp -s "$TEST_ROOT/before.nix" "$TEST_REPO/$recipe" ||
    fail "original recipe changed before verification: $*"

case "${0##*/}" in
    gh)
        [[ "${1:-}" == api ]] && has_arg repos/bytebase/dbhub/releases/latest "$@" ||
            fail "unexpected API request: $*"
        log release
        if has_arg --jq "$@" || has_arg -q "$@"; then
            has_arg .tag_name "$@" || fail "expected the release tag: $*"
            printf 'v2.1.2\n'
        else
            printf '{"tag_name":"v2.1.2"}\n'
        fi
        exit 0
        ;;
    nix) ;;
    *) fail "unexpected network command: $*" ;;
esac

case "${1:-} ${2:-}" in
    'flake metadata')
        [[ "$(pwd -P)" == "$(cd "$TEST_REPO" && pwd -P)" ]] &&
            has_arg . "$@" && has_arg --json "$@" && has_arg --no-write-lock-file "$@" ||
            fail "unexpected metadata request: $*"
        log metadata
        jq -n --arg path "$TEST_ROOT/snapshot" '{path: $path}'
        exit 0
        ;;
    'store prefetch-file')
        has_arg --unpack "$@" && has_arg --json "$@" ||
            fail "expected an unpacked source hash: $*"
        has_arg https://codeload.github.com/bytebase/dbhub/tar.gz/refs/tags/v2.1.2 "$@" ||
            has_arg https://codeload.github.com/bytebase/dbhub/tar.gz/v2.1.2 "$@" ||
            fail "unexpected source URL: $*"
        log source
        printf '{"hash":"%s"}\n' "$TEST_SOURCE_HASH"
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
    packages.x86_64-linux.dbhub | packages.x86_64-linux.dbhub.pnpmDeps)
        system=x86_64-linux
        deps_hash="$TEST_LINUX_HASH"
        ;;
    packages.aarch64-darwin.dbhub | packages.aarch64-darwin.dbhub.pnpmDeps)
        system=aarch64-darwin
        deps_hash="$TEST_DARWIN_HASH"
        ;;
    *) fail "unexpected package target: $target" ;;
esac

if [[ "$target" == *.pnpmDeps ]]; then
    grep -Fq 'version = "2.1.2";' "$candidate/$recipe" &&
        grep -Fq "hash = \"$TEST_SOURCE_HASH\";" "$candidate/$recipe" ||
        fail "dependency probe did not use the new source pins: $target"
    log "deps $system"
    if [[ "$system" == aarch64-darwin && "${TEST_FAIL_PHASE:-}" == deps ]]; then
        echo "error: a 'aarch64-darwin' builder is required but unavailable" >&2
        exit 1
    fi
    printf "error: hash mismatch in fixed-output derivation '/nix/store/00000000000000000000000000000000-dbhub-pnpm-deps.drv':\n" >&2
    printf '         specified: sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\n' >&2
    printf '            got:    %s\n' "$deps_hash" >&2
    exit 1
fi

has_arg --no-link "$@" && has_arg --no-write-lock-file "$@" &&
    { has_arg -L "$@" || has_arg --print-build-logs "$@"; } ||
    fail "missing full build flags: $*"
cmp -s "$TEST_ROOT/updated.nix" "$candidate/$recipe" ||
    fail "full build did not use the complete candidate pins: $target"
if [[ "$phase" == fresh ]]; then
    grep -qxF "build $system" "$TEST_ROOT/calls" || fail "fresh build preceded the ordinary build: $target"
    if grep -qxF "$system $ticket" "$TEST_ROOT/tickets"; then
        fail "fresh build reused the ticket for $system: $ticket"
    fi
    printf '%s %s\n' "$system" "$ticket" >>"$TEST_ROOT/tickets"
fi
log "$phase $system"
if [[ "$system" == aarch64-darwin ]]; then
    if [[ "$phase" == "${TEST_FAIL_PHASE:-}" ]]; then
        echo "error: a 'aarch64-darwin' builder is required but unavailable" >&2
        exit 1
    fi
    if [[ "${TEST_FAIL_PHASE:-}" == install-check ]]; then exit 0; fi
fi
# An ordinary build hits the cache, so only the fresh build logs the check.
if [[ "$phase" == fresh ]]; then
    echo 'dbhub> DBHub MCP initializes and executes SQL using an in-memory database.' >&2
fi
EOF
chmod +x "$test_root/bin/mock"
for command in gh nix curl wget; do
    ln -s mock "$test_root/bin/$command"
done
export PATH="$test_root/bin:$PATH"
unset NIXCFG_CURRENT_VERSION NIXCFG_SKIP_UNCHANGED TEST_FAIL_PHASE
cd "$TEST_REPO"
cp flake.nix flake.lock "$test_root/snapshot/"
touch "$test_root/snapshot/from-snapshot"
: >"$test_root/tickets"

run_updater() {
    local description="$1" outcome="$2" before="$3" status=0
    shift 3
    cp "$test_root/$before.nix" "$recipe"
    cp "$recipe" "$test_root/before.nix"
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
    if [[ "$outcome" != pass ]] && ! cmp -s "$test_root/before.nix" "$recipe"; then
        printf '%s: original recipe changed\n' "$description" >&2
        diff -u "$test_root/before.nix" "$recipe" >&2
        exit 1
    fi
    if [[ "$outcome" == unchanged ]] && ! cmp -s <(printf 'release\n') "$test_root/calls"; then
        printf '%s: expected only the release lookup, got:\n' "$description" >&2
        cat "$test_root/calls" >&2
        exit 1
    fi
}

updater=(bash "$TEST_REPO/scripts/update-dbhub.sh")
run_updater latest-version unchanged old "${updater[@]}" --latest-version
cmp <(printf '2.1.2\n') "$test_root/output"

run_updater skip-recipe-version unchanged current env NIXCFG_SKIP_UNCHANGED=1 NIXCFG_CURRENT_VERSION=2.1.1 "${updater[@]}"

for phase in deps build fresh; do
    run_updater "Darwin $phase unavailable" fail old env TEST_FAIL_PHASE="$phase" "${updater[@]}"
    grep -qxF "$phase aarch64-darwin" "$test_root/calls"
done
run_updater 'Darwin install check missing' fail old env TEST_FAIL_PHASE=install-check "${updater[@]}"
grep -qxF 'fresh aarch64-darwin' "$test_root/calls"

run_updater verified-update pass old env NIXCFG_SKIP_UNCHANGED=1 NIXCFG_CURRENT_VERSION=2.1.2 "${updater[@]}"
cmp "$test_root/updated.nix" "$recipe"
diff -u <(LC_ALL=C sort <<'EOF'
release
metadata
source
deps x86_64-linux
deps aarch64-darwin
build x86_64-linux
build aarch64-darwin
fresh x86_64-linux
fresh aarch64-darwin
EOF
) <(LC_ALL=C sort "$test_root/calls")
echo 'DBHub updater checks both platforms before publishing the new pins.'
