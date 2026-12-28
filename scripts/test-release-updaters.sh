#!/usr/bin/env bash
set -euo pipefail

repo_root="$(git -C "$(dirname "$0")"/.. rev-parse --show-toplevel)"
test_root="$(mktemp -d)"
trap 'rm -rf "${test_root}"' EXIT
export TEST_REPO="${test_root}/repo"
mkdir -p "${TEST_REPO}/pkgs/"{opencode-v2,opencode-v2-desktop} "${TEST_REPO}/scripts"
cp "${repo_root}/scripts/update-opencode-v2.sh" "${TEST_REPO}/scripts/"
cp -P "${repo_root}/scripts/update-opencode-v2-desktop.sh" "${TEST_REPO}/scripts/"
cp "${repo_root}/pkgs/opencode-v2/default.nix" "${TEST_REPO}/pkgs/opencode-v2/"
cp "${repo_root}/pkgs/opencode-v2-desktop/default.nix" "${TEST_REPO}/pkgs/opencode-v2-desktop/"
mkdir -p "${TEST_REPO}/pkgs/semble" "${test_root}/bin"
mkdir -p "${TEST_REPO}/pkgs/"{ponytail-skills,ponytail-codex}
cp "${repo_root}/scripts/update-databricks-agent-skills.sh" "${TEST_REPO}/scripts/"
mkdir -p "${TEST_REPO}/pkgs/codex"
cp "${repo_root}/scripts/update-prebuilt-github.sh" "${TEST_REPO}/scripts/"
mkdir -p "${TEST_REPO}/pkgs/pandacode"
cp "${repo_root}/pkgs/pandacode/default.nix" "${TEST_REPO}/pkgs/pandacode/"
ln -s update-prebuilt-github.sh "${TEST_REPO}/scripts/update-pandacode.sh"
mkdir -p "${TEST_REPO}/pkgs/bitbucket-cli"
cp "${repo_root}/pkgs/bitbucket-cli/default.nix" "${TEST_REPO}/pkgs/bitbucket-cli/"
ln -s update-prebuilt-github.sh "${TEST_REPO}/scripts/update-bitbucket-cli.sh"
mkdir -p "${TEST_REPO}/pkgs/cv4pve-cli"
cp "${repo_root}/pkgs/cv4pve-cli/default.nix" "${TEST_REPO}/pkgs/cv4pve-cli/"
cp -P "${repo_root}/scripts/update-cv4pve-cli.sh" "${TEST_REPO}/scripts/"
cp "${repo_root}/scripts/update-codex.sh" "${TEST_REPO}/scripts/"
cp "${repo_root}/pkgs/codex/default.nix" "${TEST_REPO}/pkgs/codex/"
cp "${repo_root}"/scripts/update-{semble,github-unstable,flake-package}.sh "${TEST_REPO}/scripts/"
cp "${repo_root}/scripts/github-auth.sh" "${TEST_REPO}/scripts/"
cp "${repo_root}"/scripts/update-{ponytail-skills,ponytail-codex}.sh "${TEST_REPO}/scripts/"
for package in ponytail-skills ponytail-codex; do
    cp "${repo_root}/pkgs/${package}/default.nix" "${TEST_REPO}/pkgs/${package}/"
done
cp "${repo_root}/flake.nix" "${TEST_REPO}/flake.nix"
cp "${repo_root}/pkgs/semble/default.nix" "${TEST_REPO}/pkgs/semble/"
for package in cmux-tui ctx vscode nagini polars-cli; do
    mkdir -p "$TEST_REPO/pkgs/$package"
    cp "$repo_root/pkgs/$package/default.nix" "$TEST_REPO/pkgs/$package/"
    cp "$repo_root/scripts/update-$package.sh" "$TEST_REPO/scripts/"
done
export TEST_MAIN_REV

cat >"${test_root}/bin/git" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == -C ]]; then
    printf '%s\n' "${TEST_REPO}"
elif [[ "${*: -1}" == HEAD ]]; then
    printf '%s\tHEAD\n' "${TEST_MAIN_REV}"
else
    printf 'abc\trefs/tags/v0.9.0\nabc\trefs/tags/v0.10.0\nabc\trefs/tags/v1.0.0-rc1\n'
fi
EOF
cat >"${test_root}/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "${*: -1}" == https://files.cmux.com/cmux-tui/latest/manifest.json ]]; then
    printf '{"commit":"%s","builtAt":"%s","binaries":{' \
        "${TEST_CMUX_REV:-0123456789012345678901234567890123456789}" \
        "${TEST_CMUX_BUILT_AT:-2026-10-19T18:02:07.125-07:00}"
    printf '"cmux-tui-x86_64-unknown-linux-musl":"%064d",' 0
    printf '"cmux-tui-aarch64-unknown-linux-musl":"%064d",' 1
    printf '"cmux-tui-x86_64-apple-darwin":"%064d"' 2
    if [[ ${TEST_CMUX_MISSING_ASSET:-0} == 0 ]]; then
        printf ',"cmux-tui-aarch64-apple-darwin":"%s"' "${TEST_CMUX_HASH:-$(printf '%064d' 3)}"
    fi
    printf '}}\n'
elif [[ "$*" == *opencode.ai/update/api/latest/cli/npm* ]]; then
    printf '{"version":"%s","metadata":{"package":"@opencode/cli"}}\n' "${TEST_OPENCODE_RELEASE:-2.1.0}"
elif [[ "$*" == *registry.npmjs.org/@opencode%2fcli-* ]]; then
    target="${@: -1}"
    version="${target##*/}"
    target="${target#https://registry.npmjs.org/@opencode%2fcli-}"
    target="${target%/*}"
    if [[ "${TEST_OPENCODE_MISSING_TARGET:-}" == "$target" ]]; then exit 22; fi
    hash="sha512-$(printf '%086s' '' | tr ' ' A)=="
    if [[ "${TEST_OPENCODE_BAD_HASH:-0}" == 1 ]]; then hash=invalid; fi
    printf '{"name":"@opencode/cli-%s","version":"%s","dist":{"integrity":"%s"}}\n' "$target" "$version" "$hash"
elif [[ "$*" == *pypi.org/pypi/nagini/json || "$*" == *pypi.org/pypi/polars-cli/json ]]; then
    jq -n --argjson yanked "${TEST_YANKED:-false}" '
        {info:{version:"9.8.7"}, urls: [
            "nagini-9.8.7-py3-none-any.whl",
            "polars_cli-9.8.7-py3-none-manylinux_2_17_x86_64.manylinux2014_x86_64.whl",
            "polars_cli-9.8.7-py3-none-manylinux_2_17_aarch64.manylinux2014_aarch64.whl",
            "polars_cli-9.8.7-py3-none-macosx_10_14_x86_64.whl",
            "polars_cli-9.8.7-py3-none-macosx_11_0_arm64.whl"
        ] | to_entries | map({
            filename:.value, packagetype:"bdist_wheel", yanked:($yanked and (.key == 0 or .key == 4)),
            url:("https://files.pythonhosted.org/packages/ab/" + .value),
            digests:{sha256:("0"*63 + ([0,.key-1]|max|tostring))}
        })}'
elif [[ "$*" == *pypi.org/pypi/semble/json* ]]; then
    printf '{"info":{"version":"0.10.0"},"urls":[
        {"packagetype":"sdist","yanked":false,"url":"https://files.pythonhosted.org/semble-0.10.0.tar.gz"},
        {"packagetype":"bdist_wheel","filename":"semble-0.10.0-py3-none-any.whl","yanked":%s,"url":"https://files.pythonhosted.org/semble-0.10.0-py3-none-any.whl"}
    ]}\n' "${TEST_SEMBLE_YANKED:-false}"
elif [[ "$*" == *update.code.visualstudio.com/api/releases/stable* ]]; then
    printf '["0.10.0"]\n'
else
    printf '{"tag_name":"%s"}\n' "${TEST_RELEASE:-3.3.0}"
fi
EOF
cat >"${test_root}/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == api ]] || exit 1
if [[ "$2" == repos/avivsinai/bitbucket-cli/releases/latest ]]; then
    printf '{"tag_name":"v0.14.0","assets":['
    printf '{"name":"bkt_0.14.0_linux_x86_64.tar.gz","digest":"sha256:%064d"},' 0
    printf '{"name":"bkt_0.14.0_linux_arm64.tar.gz","digest":"sha256:%064d"},' 1
    printf '{"name":"bkt_0.14.0_darwin_x86_64.tar.gz","digest":"sha256:%064d"}' 2
    if [[ "${TEST_BKT_MISSING_ASSET:-0}" == 0 ]]; then
        printf ',{"name":"bkt_0.14.0_darwin_arm64.tar.gz","digest":"sha256:%064d"}' 3
    fi
    printf ']}\n'
    exit
fi
if [[ "$2" == repos/Corsinvest/cv4pve-cli/releases/latest ]]; then
    printf '{"tag_name":"v2.4.0","assets":['
    printf '{"name":"cv4pve-cli-linux-x64.zip","digest":"sha256:%064d"},' 0
    printf '{"name":"cv4pve-cli-linux-arm64.zip","digest":"sha256:%064d"},' 1
    printf '{"name":"cv4pve-cli-osx-x64.zip","digest":"sha256:%064d"},' 2
    printf '{"name":"cv4pve-cli-osx-arm64.zip","digest":"sha256:%064d"}]}\n' 3
    exit
fi
if [[ "$2" == repos/aicodeking/pandacode/releases/latest ]]; then
    printf '{"tag_name":"%s","assets":[' "${TEST_PANDACODE_RELEASE:-v2.0.0}"
    printf '{"name":"PandaCode-Linux-x86_64.AppImage","digest":"sha256:%064d"},' 0
    printf '{"name":"PandaCode-Linux-aarch64.AppImage","digest":"sha256:%064d"}' 1
    if [[ "${TEST_PANDACODE_MISSING_ASSET:-0}" == 0 ]]; then
        printf ',{"name":"PandaCode-macOS-arm64.app.tar.gz","digest":"sha256:%064d"}' 2
    fi
    printf ']}\n'
    exit
fi
if [[ "$2" == repos/openai/codex/releases/latest ]]; then
    printf '{"tag_name":"%s","assets":[' "${TEST_CODEX_RELEASE:-rust-v0.200.0}"
    printf '{"name":"codex-package-x86_64-unknown-linux-musl.tar.gz","digest":"sha256:%064d"}' 0
    if [[ "${TEST_CODEX_MISSING_ASSET:-0}" == 0 ]]; then
        printf ',{"name":"codex-package-aarch64-apple-darwin.tar.gz","digest":"sha256:%064d"}' 1
    fi
    printf ']}\n'
    exit
fi
printf '{"tag_name":"%s"}\n' "${TEST_RELEASE:-3.3.0}"
EOF
cat >"${test_root}/bin/nix" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == store ]]; then
    [[ ${TEST_NO_PREFETCH:-0} == 0 ]] || exit 1
    if [[ "$*" == *files.pythonhosted.org/semble-* ]]; then
        [[ "$*" == 'store prefetch-file --json https://files.pythonhosted.org/semble-0.10.0-py3-none-any.whl' ]] || exit 1
    fi
    hash=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
    if [[ "$*" == *opencode.ai* ]]; then
        case "$*" in
        "store prefetch-file --json https://opencode.ai/files/bin/2.1.0/opencode-desktop-linux-x86_64.AppImage")
            hash=BAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
            ;;
        "store prefetch-file --json https://opencode.ai/files/bin/2.1.0/opencode-desktop-mac-arm64.dmg")
            [[ ${TEST_OPENCODE_MISSING_DESKTOP:-0} == 0 ]] || exit 1
            hash=CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
            [[ ${TEST_OPENCODE_BAD_DESKTOP_HASH:-0} == 0 ]] || hash=CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB=
            ;;
        *) exit 1 ;;
        esac
    fi
    printf '{"hash":"sha256-%s"}\n' "$hash"
elif [[ "$1" == hash ]]; then
    if [[ ${TEST_DISTINCT_DIGESTS:-0} == 1 ]]; then
        [[ "$*" == "hash convert --hash-algo sha256 --to sri "* && "${*: -1}" =~ ^0{63}([0-3])$ ]] || exit 1
        endings=(A E I M)
        printf 'sha256-%42s%s=\n' '' "${endings[${BASH_REMATCH[1]}]}" | tr ' ' A
    else
        printf 'sha256-TESTHASH\n'
    fi
elif [[ "$1" == flake ]]; then
    printf '%s\n' "$*" >>"${TEST_REPO}/builds.log"
    echo 'updated input' >>"${TEST_REPO}/flake.lock"
    exit "${TEST_FLAKE_FAILURE:-0}"
elif [[ "$1" == eval && "$*" == *opencode-v2-desktop* ]]; then
    printf '%s\n' "$*" >>"${TEST_REPO}/builds.log"
    exit "${TEST_OPENCODE_EVAL_FAILURE:-0}"
else
    printf '%s\n' "$*" >>"${TEST_REPO}/builds.log"
    exit "${TEST_BUILD_FAILURE:-0}"
fi
EOF
chmod +x "${test_root}/bin/"*
export PATH="${test_root}/bin:${PATH}"

[[ "$("$TEST_REPO/scripts/update-pandacode.sh" --latest-version)" == 2.0.0 ]]
cmp "$repo_root/pkgs/pandacode/default.nix" "$TEST_REPO/pkgs/pandacode/default.nix"
test ! -e "${TEST_REPO}/builds.log"

"${TEST_REPO}/scripts/update-opencode-v2.sh" --dry-run >/dev/null
cmp "${repo_root}/pkgs/opencode-v2/default.nix" "${TEST_REPO}/pkgs/opencode-v2/default.nix"
cmp "${repo_root}/pkgs/opencode-v2-desktop/default.nix" "${TEST_REPO}/pkgs/opencode-v2-desktop/default.nix"
test ! -e "${TEST_REPO}/builds.log"

cmux="${TEST_REPO}/pkgs/cmux-tui/default.nix"
export TEST_DISTINCT_DIGESTS=1
printf '# existing cmux-tui changes\n' >>"$cmux"
cp "$cmux" "${test_root}/cmux-tui.before"
for failure in commit date calendar asset digest build; do
    case "$failure" in
    commit) fail_env=TEST_CMUX_REV=bad ;;
    date) fail_env=TEST_CMUX_BUILT_AT=today ;;
    calendar) fail_env=TEST_CMUX_BUILT_AT=2026-02-31T12:00:00Z ;;
    asset) fail_env=TEST_CMUX_MISSING_ASSET=1 ;;
    digest) fail_env=TEST_CMUX_HASH=invalid ;;
    build) fail_env=TEST_BUILD_FAILURE=1 ;;
    esac
    if env "$fail_env" "${TEST_REPO}/scripts/update-cmux-tui.sh" >"${test_root}/cmux-tui.log" 2>&1; then
        echo "Expected cmux-tui $failure failure" >&2
        exit 1
    fi
    cmp "${test_root}/cmux-tui.before" "$cmux"
    if [[ "$failure" != build ]]; then
        test ! -e "${TEST_REPO}/builds.log"
    elif [[ ! -e "${TEST_REPO}/builds.log" ]]; then
        cat "${test_root}/cmux-tui.log" >&2
        echo 'Expected cmux-tui to attempt the build' >&2
        exit 1
    fi
done
cmux_build='build .#cmux-tui --no-link'
cmp <(printf '%s\n' "$cmux_build") "${TEST_REPO}/builds.log"
"${TEST_REPO}/scripts/update-cmux-tui.sh" >/dev/null
rg -qF 'rev = "0123456789012345678901234567890123456789";' "$cmux"
rg -qF 'version = "0.1.0-unstable-2026-10-20";' "$cmux"
while read -r system ending; do
    sed -n "/^    $system = {/,/^    };/p" "$cmux" | rg -q "hash = \"sha256-A{42}$ending=\";"
done <<'EOF'
x86_64-linux A
aarch64-linux E
x86_64-darwin I
aarch64-darwin M
EOF
rg -qxF '# existing cmux-tui changes' "$cmux"
cp "$cmux" "${test_root}/cmux-tui.updated"
NIXCFG_SKIP_UNCHANGED=1 TEST_BUILD_FAILURE=1 "${TEST_REPO}/scripts/update-cmux-tui.sh" >/dev/null
cmp "${test_root}/cmux-tui.updated" "$cmux"
cmp <(printf '%s\n' "$cmux_build" "$cmux_build") "${TEST_REPO}/builds.log"
sed -i 's/sha256-A\{43\}=/sha256-OLDHASH/' "$cmux"
NIXCFG_SKIP_UNCHANGED=1 "${TEST_REPO}/scripts/update-cmux-tui.sh" >/dev/null
cmp "${test_root}/cmux-tui.updated" "$cmux"
cmp <(printf '%s\n' "$cmux_build" "$cmux_build" "$cmux_build") "${TEST_REPO}/builds.log"
unset TEST_DISTINCT_DIGESTS

for package in ctx vscode; do
    NIXCFG_SKIP_UNCHANGED=1 NIXCFG_CURRENT_VERSION=0.10.0 TEST_NO_PREFETCH=1 TEST_BUILD_FAILURE=1 \
        "$TEST_REPO/scripts/update-$package.sh" >/dev/null
    if NIXCFG_SKIP_UNCHANGED=1 NIXCFG_CURRENT_VERSION=0.9.0 TEST_BUILD_FAILURE=1 "$TEST_REPO/scripts/update-$package.sh" >/dev/null 2>&1; then
        echo "Expected $package to verify a changed release" >&2
        exit 1
    fi
    cmp "$repo_root/pkgs/$package/default.nix" "$TEST_REPO/pkgs/$package/default.nix"
    NIXCFG_SKIP_UNCHANGED=1 NIXCFG_CURRENT_VERSION=0.9.0 "$TEST_REPO/scripts/update-$package.sh" >/dev/null
    rg -qxF "build .#$package --no-link" "$TEST_REPO/builds.log"
    rg -qF 'version = "0.10.0";' "$TEST_REPO/pkgs/$package/default.nix"
done

cli="${TEST_REPO}/pkgs/opencode-v2/default.nix"
desktop="${TEST_REPO}/pkgs/opencode-v2-desktop/default.nix"
NIXCFG_BULK_HOST=wodan "${TEST_REPO}/scripts/update-opencode-v2.sh" >/dev/null
for recipe in "$cli" "$desktop"; do
    rg -qF 'version = "2.1.0";' "$recipe"
done
test "$(rg -c 'hash = "sha512-A{86}==";' "$cli")" = 4
sed -n '/x86_64-linux = {/,/};/p' "$desktop" | rg -q 'hash = "sha256-BA{42}=";'
sed -n '/aarch64-darwin = {/,/};/p' "$desktop" | rg -q 'hash = "sha256-CA{42}=";'
linux_build='build .#opencode-v2 .#opencode-v2-desktop --no-link --no-write-lock-file'
darwin_eval='eval --raw .#packages.aarch64-darwin.opencode-v2-desktop.drvPath --no-write-lock-file'
cmp <(printf '%s\n' "$linux_build" "$darwin_eval") <(tail -n 2 "${TEST_REPO}/builds.log")
cp "${TEST_REPO}/builds.log" "${test_root}/builds.before"
cp "$cli" "${test_root}/opencode-v2.before"
cp "$desktop" "${test_root}/opencode-v2-desktop.before"
"${TEST_REPO}/scripts/update-opencode-v2-desktop.sh" >/dev/null
cmp "${test_root}/builds.before" "${TEST_REPO}/builds.log"
cmp "${test_root}/opencode-v2.before" "$cli"
cmp "${test_root}/opencode-v2-desktop.before" "$desktop"
for package in opencode-v2 opencode-v2-desktop; do
    recipe="${TEST_REPO}/pkgs/$package/default.nix"
    cp "${repo_root}/pkgs/$package/default.nix" "$recipe"
    printf '# existing user changes in %s\n' "$package" >>"$recipe"
    cp "$recipe" "${test_root}/$package.before"
done
for failure in major target integrity missing-desktop invalid-desktop build eval; do
    export TEST_OPENCODE_RELEASE=2.1.0 TEST_OPENCODE_MISSING_TARGET='' TEST_OPENCODE_BAD_HASH=0 TEST_BUILD_FAILURE=0
    export TEST_OPENCODE_MISSING_DESKTOP=0 TEST_OPENCODE_BAD_DESKTOP_HASH=0 TEST_OPENCODE_EVAL_FAILURE=0
    case "$failure" in
    major) TEST_OPENCODE_RELEASE=3.0.0 ;;
    target) TEST_OPENCODE_MISSING_TARGET=darwin-arm64 ;;
    integrity) TEST_OPENCODE_BAD_HASH=1 ;;
    missing-desktop) TEST_OPENCODE_MISSING_DESKTOP=1 ;;
    invalid-desktop) TEST_OPENCODE_BAD_DESKTOP_HASH=1 ;;
    build) TEST_BUILD_FAILURE=1 ;;
    eval) TEST_OPENCODE_EVAL_FAILURE=1 ;;
    esac
    if "${TEST_REPO}/scripts/update-opencode-v2.sh" >/dev/null 2>&1; then
        echo "Expected OpenCode $failure failure" >&2
        exit 1
    fi
    cmp "${test_root}/opencode-v2.before" "$cli"
    cmp "${test_root}/opencode-v2-desktop.before" "$desktop"
    case "$failure" in
    build) printf '%s\n' "$linux_build" >>"${test_root}/builds.before" ;;
    eval) printf '%s\n' "$linux_build" "$darwin_eval" >>"${test_root}/builds.before" ;;
    esac
    cmp "${test_root}/builds.before" "${TEST_REPO}/builds.log"
done
unset TEST_OPENCODE_RELEASE TEST_OPENCODE_MISSING_TARGET TEST_OPENCODE_BAD_HASH TEST_BUILD_FAILURE
unset TEST_OPENCODE_MISSING_DESKTOP TEST_OPENCODE_BAD_DESKTOP_HASH TEST_OPENCODE_EVAL_FAILURE

TEST_OPENCODE_RELEASE=3.0.0 "${TEST_REPO}/scripts/update-opencode-v2-desktop.sh" 2.1.0 >/dev/null
for recipe in "$cli" "$desktop"; do
    rg -qF 'version = "2.1.0";' "$recipe"
done

"${TEST_REPO}/scripts/update-pandacode.sh" >/dev/null
rg -q 'version = "2.0.0";' "${TEST_REPO}/pkgs/pandacode/default.nix"
[[ "$(rg -c 'hash = "sha256-TESTHASH";' "${TEST_REPO}/pkgs/pandacode/default.nix")" -eq 3 ]]
rg -q '^build .#pandacode --no-link$' "${TEST_REPO}/builds.log"
NIXCFG_SKIP_UNCHANGED=1 TEST_BUILD_FAILURE=1 "$TEST_REPO/scripts/update-pandacode.sh" >/dev/null
sed -i 's/sha256-TESTHASH/sha256-OLDHASH/' "$TEST_REPO/pkgs/pandacode/default.nix"
cp "$TEST_REPO/pkgs/pandacode/default.nix" "$test_root/pandacode.before"
if NIXCFG_SKIP_UNCHANGED=1 TEST_BUILD_FAILURE=1 "$TEST_REPO/scripts/update-pandacode.sh" >/dev/null 2>&1; then exit 1; fi
cmp "$test_root/pandacode.before" "$TEST_REPO/pkgs/pandacode/default.nix"
cp "${repo_root}/pkgs/pandacode/default.nix" "${TEST_REPO}/pkgs/pandacode/"
if TEST_PANDACODE_RELEASE=v2.0.0-alpha "$TEST_REPO/scripts/update-pandacode.sh" >/dev/null 2>&1; then exit 1; fi
if TEST_PANDACODE_MISSING_ASSET=1 "${TEST_REPO}/scripts/update-pandacode.sh" >/dev/null 2>&1; then
    echo 'Expected PandaCode missing asset failure' >&2
    exit 1
fi
cmp "${repo_root}/pkgs/pandacode/default.nix" "${TEST_REPO}/pkgs/pandacode/default.nix"

"${TEST_REPO}/scripts/update-bitbucket-cli.sh" >/dev/null
rg -q 'version = "0.14.0";' "${TEST_REPO}/pkgs/bitbucket-cli/default.nix"
[[ "$(rg -c 'hash = "sha256-TESTHASH";' "${TEST_REPO}/pkgs/bitbucket-cli/default.nix")" -eq 4 ]]
rg -q '^build .#bitbucket-cli --no-link$' "${TEST_REPO}/builds.log"
cp "${repo_root}/pkgs/bitbucket-cli/default.nix" "${TEST_REPO}/pkgs/bitbucket-cli/"
if TEST_BKT_MISSING_ASSET=1 "${TEST_REPO}/scripts/update-bitbucket-cli.sh" >/dev/null 2>&1; then
    echo 'Expected bitbucket-cli missing asset failure' >&2
    exit 1
fi
cmp "${repo_root}/pkgs/bitbucket-cli/default.nix" "${TEST_REPO}/pkgs/bitbucket-cli/default.nix"

cv4pve_cli="${TEST_REPO}/pkgs/cv4pve-cli/default.nix"
TEST_DISTINCT_DIGESTS=1 "${TEST_REPO}/scripts/update-cv4pve-cli.sh" >/dev/null
rg -qF 'version = "2.4.0";' "$cv4pve_cli"
while read -r system ending; do
    sed -n "/^    $system = {/,/^    };/p" "$cv4pve_cli" | rg -q "hash = \"sha256-A{42}$ending=\";"
done <<'EOF'
x86_64-linux A
aarch64-linux E
x86_64-darwin I
aarch64-darwin M
EOF
rg -qxF 'build .#cv4pve-cli --no-link' "${TEST_REPO}/builds.log"

for package in nagini polars-cli; do
    recipe="$TEST_REPO/pkgs/$package/default.nix"
    updater="$TEST_REPO/scripts/update-$package.sh"
    for failure in TEST_YANKED=true TEST_BUILD_FAILURE=1; do
        if env "$failure" "$updater" >"$test_root/update.log" 2>&1; then
            echo "Expected $package to reject $failure" >&2
            exit 1
        fi
        cmp "$repo_root/pkgs/$package/default.nix" "$recipe"
    done
    TEST_DISTINCT_DIGESTS=1 "$updater" >/dev/null
    rg -qF 'version = "9.8.7";' "$recipe"
    rg -qxF "build .#$package --no-link" "$TEST_REPO/builds.log"
    NIXCFG_SKIP_UNCHANGED=1 TEST_DISTINCT_DIGESTS=1 TEST_BUILD_FAILURE=1 "$updater" >/dev/null
done
cmp <(sed '/pname = "nagini";/,$d' "$repo_root/pkgs/nagini/default.nix") \
    <(sed '/pname = "nagini";/,$d' "$TEST_REPO/pkgs/nagini/default.nix")
rg -q 'hash = "sha256-A{43}=";' "$TEST_REPO/pkgs/nagini/default.nix"
polars="$TEST_REPO/pkgs/polars-cli/default.nix"
[[ $(rg -c 'polars_cli-9.8.7-py3-none-' "$polars") == 4 ]]
while read -r system ending; do
    sed -n "/^    $system = {/,/^    };/p" "$polars" | rg -q "hash = \"sha256-A{42}$ending=\";"
done <<'EOF'
x86_64-linux A
aarch64-linux E
x86_64-darwin I
aarch64-darwin M
EOF

if TEST_SEMBLE_YANKED=true "${TEST_REPO}/scripts/update-semble.sh" >/dev/null 2>&1; then
    echo 'Expected Semble to reject the withdrawn wheel' >&2
    exit 1
fi
cmp "${repo_root}/pkgs/semble/default.nix" "${TEST_REPO}/pkgs/semble/default.nix"
NIXCFG_SKIP_UNCHANGED=1 "${TEST_REPO}/scripts/update-semble.sh" >/dev/null
rg -qxF 'build .#semble --no-link' "${TEST_REPO}/builds.log"
NIXCFG_SKIP_UNCHANGED=1 TEST_BUILD_FAILURE=1 "${TEST_REPO}/scripts/update-semble.sh" >/dev/null
if TEST_BUILD_FAILURE=1 "${TEST_REPO}/scripts/update-semble.sh" >/dev/null 2>&1; then
    echo 'Expected the explicit Semble updater to verify the current release' >&2
    exit 1
fi
rg -q 'version = "0.10.0";' "${TEST_REPO}/pkgs/semble/default.nix"
# Dependency versions and hashes must remain untouched.
sed '/pname = "semble";/,$d' "${repo_root}/pkgs/semble/default.nix" >"${test_root}/before"
sed '/pname = "semble";/,$d' "${TEST_REPO}/pkgs/semble/default.nix" >"${test_root}/after"
cmp "${test_root}/before" "${test_root}/after"

"${TEST_REPO}/scripts/update-codex.sh" >/dev/null
rg -q 'version = "0.200.0";' "${TEST_REPO}/pkgs/codex/default.nix"
[[ "$(rg -c 'hash = "sha256-TESTHASH";' "${TEST_REPO}/pkgs/codex/default.nix")" -eq 2 ]]
for failure in tag asset; do
    cp "${repo_root}/pkgs/codex/default.nix" "${TEST_REPO}/pkgs/codex/"
    export TEST_CODEX_RELEASE=rust-v0.200.0 TEST_CODEX_MISSING_ASSET=0
    if [[ "$failure" == tag ]]; then TEST_CODEX_RELEASE=rust-v0.200.0-alpha; else TEST_CODEX_MISSING_ASSET=1; fi
    if "${TEST_REPO}/scripts/update-codex.sh" >/dev/null 2>&1; then
        echo "Expected Codex ${failure} failure" >&2
        exit 1
    fi
    cmp "${repo_root}/pkgs/codex/default.nix" "${TEST_REPO}/pkgs/codex/default.nix"
done
export TEST_CODEX_RELEASE=rust-v0.200.0 TEST_CODEX_MISSING_ASSET=0

export TEST_BUILD_FAILURE=1
for package in semble codex; do
    cp "${repo_root}/pkgs/${package}/default.nix" "${TEST_REPO}/pkgs/${package}/default.nix"
    if "${TEST_REPO}/scripts/update-${package}.sh" >/dev/null 2>&1; then
        echo "Expected ${package} build failure" >&2
        exit 1
    fi
    cmp "${repo_root}/pkgs/${package}/default.nix" "${TEST_REPO}/pkgs/${package}/default.nix"
done
# Failed input updates and builds must preserve pre-existing lockfile changes.
printf 'existing user changes\n' >"${TEST_REPO}/flake.lock"
cp "${TEST_REPO}/flake.lock" "${test_root}/flake.lock.before"
if bash "${TEST_REPO}/scripts/update-flake-package.sh" skills skills >/dev/null 2>&1; then
    echo 'Expected flake package build failure' >&2
    exit 1
fi
cmp "${test_root}/flake.lock.before" "${TEST_REPO}/flake.lock"
export TEST_BUILD_FAILURE=0 TEST_FLAKE_FAILURE=1
if bash "${TEST_REPO}/scripts/update-flake-package.sh" skills skills >/dev/null 2>&1; then
    echo 'Expected flake update failure' >&2
    exit 1
fi
cmp "${test_root}/flake.lock.before" "${TEST_REPO}/flake.lock"
export TEST_FLAKE_FAILURE=0
bash "${TEST_REPO}/scripts/update-databricks-agent-skills.sh" >/dev/null
rg -qxF 'flake update --no-warn-dirty databricks-agent-skills' "${TEST_REPO}/builds.log"
rg -q '^updated input$' "${TEST_REPO}/flake.lock"
rg -q '^build .#databricks-agent-skills --no-link$' "${TEST_REPO}/builds.log"

"${TEST_REPO}/scripts/update-ponytail-codex.sh" >/dev/null
for package in ponytail-skills ponytail-codex; do
    rg -q 'version = "0.10.0";' "${TEST_REPO}/pkgs/${package}/default.nix"
    rg -q "^build .#${package} --no-link$" "${TEST_REPO}/builds.log"
done
echo 'Release updater regression checks passed.'
