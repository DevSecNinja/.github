#!/usr/bin/env bash
#
# Runs scripts/links/inputs.sh's arguments through real lychee, the way
# lychee-action runs them (`eval lychee ... ${ARGS}` in the checkout), to prove
# what the reusable link check relies on: lychee reads .lycheeignore from the
# repository root next to --config, `root-dir` resolves root-relative links,
# `exclude-paths` regexes match the inputs of both modes, and the shared config
# skips release-please's generated github.com links and the hosts that answer
# 403 to CI runners. The lychee
# version is the one this repository's caller pins (links-caller.yml), so the
# test follows its Renovate bumps.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
inputs_script="${repo_root}/scripts/links/inputs.sh"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

version="$(grep -A1 'renovate: datasource=crate depName=lychee' "${repo_root}/.github/workflows/links-caller.yml" |
    sed -n 's/.*lychee-version: "\([^"]*\)".*/\1/p')"
[[ -n "${version}" ]] || fail "no lychee-version in .github/workflows/links-caller.yml"

asset="lychee-$(uname -m)-unknown-linux-gnu.tar.gz"
url="https://github.com/lycheeverse/lychee/releases/download/lychee-v${version}/${asset}"
(
    cd "${tmp_dir}"
    curl -fsSL --retry 3 -o "${asset}" "${url}"
    curl -fsSL --retry 3 -o "${asset}.sha256" "${url}.sha256"
    echo "$(grep -oE '[0-9a-f]{64}' "${asset}.sha256" | head -n1)  ${asset}" | sha256sum -c --quiet
    tar -xzf "${asset}"
)
lychee_bin="$(find "${tmp_dir}" -name lychee -type f -perm -u+x | head -n1)"
[[ -x "${lychee_bin}" ]] || fail "lychee ${version} not found in ${asset}"

git_() {
    git -C "${work}" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
        -c core.hooksPath=/dev/null -c core.excludesFile=/dev/null "$@" >/dev/null
}

# docs/a.md: a root-relative link to an existing file (needs root-dir) and a
# link to a missing file that .lycheeignore excludes; services/a/README.md: a
# broken link in a file that exclude-paths skips. HEAD is a PR merge commit
# that changes both files (and not .lycheeignore, so changed mode stays on).
work="${tmp_dir}/repo"
mkdir -p "${work}/docs" "${work}/services/a"
git_ init -q -b main
echo "# Base" >"${work}/docs/b.md"
printf 'gone\\.md\n' >"${work}/.lycheeignore"
git_ add -A
git_ commit -q -m base
git_ checkout -q -b pr
printf '[root](/docs/b.md) [gone](gone.md)\n' >"${work}/docs/a.md"
printf '[broken](../nowhere.md)\n' >"${work}/services/a/README.md"
# Top-level names lychee would read as a URL, a comment or a glob unless escaped.
odd=('x:y.md' '#h.md' ' #s.md' '[g].md')
mkdir "${work}/~"
# A literal ~ directory: lychee expands a leading ~ in globs, and the space makes
# this name one.
# shellcheck disable=SC2088
odd+=('~/t s.md')
for name in "${odd[@]}"; do
    printf '[broken](missing.md)\n' >"${work}/${name}"
done
git_ add -A
git_ commit -q -m change
git_ checkout -q main
git_ merge -q --no-ff -m merge pr

# Exit code of lychee for MODE $1 with the inputs.sh environment in the rest.
check() {
    local out="${tmp_dir}/out" envf="${tmp_dir}/env" args
    : >"${envf}"
    (cd "${work}" && env MODE="$1" INPUTS_FILE="${tmp_dir}/inputs" GITHUB_OUTPUT="${out}" GITHUB_ENV="${envf}" \
        LYCHEE_VERSION="${version}" PATHS='**/*.md' ARGS=--offline "${@:2}" bash "${inputs_script}") >/dev/null ||
        fail "inputs.sh failed"
    args="$(sed -n 's/^args=//p' "${out}")"
    # Changed mode must really list the changed files, not fall back to the globs.
    [[ "$1" != changed ]] || ! grep -Fqx -- '**/*.md' "${tmp_dir}/inputs" || fail "changed mode fell back to all files"
    rm -f "${out}" "${work}/.lycheecache"
    # lychee-action's entrypoint, with $GITHUB_ENV exported and ARGS unquoted:
    # eval lychee ${CHECKBOX} ${FORMAT} --output ${LYCHEE_TMP} ${ARGS}
    (
        while IFS= read -r line; do export "${line%%=*}=${line#*=}"; done <"${envf}"
        cd "${work}"
        ARGS="${args}"
        # shellcheck disable=SC2086 # unquoted on purpose, as lychee-action does
        eval '"${lychee_bin}"' --format markdown --output "${tmp_dir}/report.md" ${ARGS}
    ) >/dev/null 2>&1 && echo 0 || echo "$?"
}

all=(ROOT_DIR=. EXCLUDE_PATHS=$'^services/\n^[^/]+$\n^~/')
[[ "$(check all "${all[@]}")" == 0 ]] || fail "all inputs set: lychee must pass:"$'\n'"$(cat "${tmp_dir}/report.md")"
[[ "$(check changed "${all[@]}")" == 0 ]] || fail "changed mode: lychee must pass:"$'\n'"$(cat "${tmp_dir}/report.md")"
[[ "$(check all EXCLUDE_PATHS=$'^services/\n^[^/]+$\n^~/')" == 2 ]] || fail "without root-dir the root-relative link must fail"
# Every oddly named changed file is checked as a local file.
[[ "$(check changed ROOT_DIR=. EXCLUDE_PATHS='^services/')" == 2 ]] || fail "changed mode must check the odd names"
for name in "${odd[@]}"; do
    grep -Fxq "### Errors in ${name}" "${tmp_dir}/report.md" ||
        fail "changed mode must check '${name}':"$'\n'"$(cat "${tmp_dir}/report.md")"
done
[[ "$(check all ROOT_DIR=.)" == 2 ]] || fail "without exclude-paths the services/ link must fail"
[[ "$(check changed ROOT_DIR=.)" == 2 ]] || fail "changed mode without exclude-paths must fail"
mv "${work}/.lycheeignore" "${tmp_dir}/ignore"
[[ "$(check all "${all[@]}")" == 2 ]] || fail "without .lycheeignore the gone.md link must fail"

# A PR can't inject commands through the unquoted, globbed args: a file whose
# name matches a pattern word must not reach the eval.
mkdir -p "${work}/'^x"
touch "${work}/'^x/.';touch PWNED;'\$'"
check all ROOT_DIR=. EXCLUDE_PATHS=$'^x/.*$\n^services/\n^[^/]+$\n^~/' >/dev/null
[[ ! -e "${work}/PWNED" ]] || fail "a file name matching an exclude-paths glob ran a command"

# The shared config drops release-please's generated github.com links (a
# release PR's CHANGELOG.md holds hundreds of commit links, and github.com
# throttles that burst with 503s) but keeps every other github.com link. It also
# drops the hosts that answer 403 to CI runners, but not look-alike hosts.
printf '%s\n' \
    '[c](https://github.com/o/r/commit/0123abc) [d](https://github.com/o/r/compare/v1.0.0...v1.1.0)' \
    '[t](https://github.com/o/r/releases/tag/v1.1.0) [p](https://github.com/o/r/pull/12)' \
    '[b](https://github.com/o/r/blob/main/README.md) [r](https://github.com/o/r/releases)' \
    '[n](https://www.npmjs.com/package/mcp-remote) [d](https://dash.cloudflare.com/one/)' \
    '[nn](https://www.npmjs.community/x) [dn](https://dash.cloudflare.community/)' >"${tmp_dir}/CHANGELOG.md"
dumped="$("${lychee_bin}" --config "${repo_root}/scripts/links/lychee.toml" --dump "${tmp_dir}/CHANGELOG.md" | sort | tr '\n' ' ')"
want="https://dash.cloudflare.community/ https://github.com/o/r/blob/main/README.md https://github.com/o/r/pull/12 https://github.com/o/r/releases https://www.npmjs.community/x "
[[ "${dumped}" == "${want}" ]] || fail "shared config: want only '${want}' checked, got '${dumped}'"

echo "✓ links: lychee ${version} reads .lycheeignore, root-dir and exclude-paths work in both modes, and the shared config skips release-please links and 403-only hosts."
