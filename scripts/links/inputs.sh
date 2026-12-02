#!/usr/bin/env bash
#
# Picks the files and the lychee arguments of a link check, for
# .github/workflows/links.yml. Inputs (env): MODE (`changed`: the files a pull
# request changes, `all`: every file), PATHS (newline-separated globs of the
# files to check), CONFIG (the repository's lychee config, default
# lychee.toml), ARGS (extra lychee arguments), LYCHEE_VERSION (e.g. 0.24.2),
# INPUTS_FILE (where to write the inputs) and BASE (changed mode: the commit to
# diff against, default HEAD^1, the base side of a pull request's merge commit).
#
# Writes one lychee input per line to $INPUTS_FILE (lychee --files-from) and
# sets the step outputs `count` (number of inputs; 0 skips the check), `args`
# and `lychee-version` (with the `v` prefix lychee-action expects). Without
# $CONFIG in the repository, the shared lychee.toml next to this script is
# used. When a pull request changes $CONFIG, every file is checked.

set -euo pipefail

: "${MODE:?}" "${INPUTS_FILE:?}" "${LYCHEE_VERSION:?}"
CONFIG="${CONFIG:-lychee.toml}"
ARGS="${ARGS:-}"
BASE="${BASE:-HEAD^1}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/stdout}"

error() {
    echo "::error::$*"
    exit 1
}

version="${LYCHEE_VERSION#v}"
[[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || error "lychee-version must be a version like 0.24.2, got '${LYCHEE_VERSION}'"

# lychee-action evaluates its args in a shell: allow only plain relative paths.
[[ "${CONFIG}" =~ ^[A-Za-z0-9._][A-Za-z0-9._/-]*$ && "${CONFIG}" != *..* ]] ||
    error "config must be a relative path of letters, digits, '.', '_', '-' and '/', got '${CONFIG}'"

# A changed file name as a lychee input: lychee reads any input with glob
# metacharacters as a glob, so escape them the way glob::Pattern::escape does.
glob_escape() {
    local name="$1" escaped="" char i
    for ((i = 0; i < ${#name}; i++)); do
        char="${name:i:1}"
        case "${char}" in
        '[' | ']' | '*' | '?') escaped+="[${char}]" ;;
        *) escaped+="${char}" ;;
        esac
    done
    printf '%s' "${escaped}"
}

globs=()
while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "${line}" ]] || continue
    [[ "${line}" != [#-]* ]] || error "paths entries can't start with '#' or '-', got '${line}'"
    globs+=("${line}")
done <<<"${PATHS:-}"
((${#globs[@]})) || error "paths must list at least one glob"

if [[ -f "${CONFIG}" ]]; then
    config="${CONFIG}"
else
    config="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lychee.toml"
    echo "No ${CONFIG} in the repository; using the shared default config."
fi

if [[ "${MODE}" == changed ]]; then
    if ! git rev-parse --verify --quiet "${BASE}^{commit}" >/dev/null; then
        echo "::notice::${BASE} isn't available (shallow checkout?); checking every file."
        MODE=all
    elif ! git diff --quiet "${BASE}" HEAD -- "${CONFIG}"; then
        # Added, edited or deleted: the config of every file changes.
        echo "This change edits ${CONFIG}; checking every file."
        MODE=all
    elif [[ ! -f "${CONFIG}" ]] && ! git diff --quiet "${BASE}" HEAD -- scripts/links/lychee.toml; then
        # DevSecNinja/.github itself: the shared config under test changed.
        echo "This change edits the shared config; checking every file."
        MODE=all
    fi
fi

case "${MODE}" in
changed)
    pathspecs=()
    for glob in "${globs[@]}"; do
        pathspecs+=(":(glob)${glob#./}")
    done
    # Added, copied, modified, renamed and type-changed (a symlink replaced by a
    # file) files; deleted ones have nothing to check.
    # A ./ prefix keeps a name starting with '#' from reading as a comment.
    git -c core.quotePath=false diff --name-only --diff-filter=ACMRT -z "${BASE}" HEAD -- "${pathspecs[@]}" |
        while IFS= read -r -d '' file; do
            printf './%s\n' "$(glob_escape "${file}")"
        done >"${INPUTS_FILE}"
    ;;
all)
    printf '%s\n' "${globs[@]}" >"${INPUTS_FILE}"
    ;;
*)
    error "MODE must be 'changed' or 'all', got '${MODE}'"
    ;;
esac

count="$(grep -c '' "${INPUTS_FILE}" || true)"
if [[ "${count}" == 0 ]]; then
    echo "No changed file matches the paths; nothing to check."
else
    echo "Checking ${count} input(s):"
    cat "${INPUTS_FILE}"
fi

# Uncached: error statuses (a broken link is re-checked on every run) and 429.
# --hidden: globs include .github/ and other dot directories, like the changed files do.
args="--config '${config}' --no-progress --hidden --cache --cache-exclude-status '400..=599' --files-from '${INPUTS_FILE}'"
if [[ -n "${ARGS//[[:space:]]/}" ]]; then
    args+=" ${ARGS//$'\n'/ }"
fi

{
    echo "count=${count}"
    echo "lychee-version=v${version}"
    echo "args=${args}"
} >>"${GITHUB_OUTPUT}"
