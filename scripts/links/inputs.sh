#!/usr/bin/env bash
#
# Picks the files and the lychee arguments of a link check, for
# .github/workflows/links.yml. Inputs (env): MODE (`changed`: the files a pull
# request changes, `all`: every file), PATHS (newline-separated globs of the
# files to check), CONFIG (the repository's lychee config, default
# lychee.toml), ROOT_DIR (repo-relative directory for root-relative links),
# EXCLUDE_PATHS (newline-separated regexes of file paths to skip), ARGS (extra
# lychee arguments), LYCHEE_VERSION (e.g. 0.24.2),
# INPUTS_FILE (where to write the inputs) and BASE (changed mode: the commit to
# diff against, default HEAD^1, the base side of a pull request's merge commit).
#
# Writes one lychee input per line to $INPUTS_FILE (lychee --files-from) and
# sets the step outputs `count` (number of inputs; 0 skips the check), `args`
# and `lychee-version` (with the `v` prefix lychee-action expects).
#
# lychee-action runs `eval lychee ... ${ARGS}` with ARGS unquoted, so the shell
# globs every word of `args` against the checkout before the eval: a word with
# * ? or [ could expand to a PR-controlled file name, and the eval would run
# it. `args` therefore holds no values, only "$DEVSECNINJA_LINKS_*" references
# (no glob characters); the values go to $GITHUB_ENV, so the eval expands each
# one exactly once, inside double quotes. Without
# $CONFIG in the repository, the shared lychee.toml next to this script is
# used. When a pull request changes $CONFIG or .lycheeignore (URL excludes,
# which lychee reads from the working directory), every file is checked.
# Inputs are repo-relative paths (docs/a.md) in both modes, so an EXCLUDE_PATHS
# regex such as ^services/ matches changed files and expanded globs alike.

set -euo pipefail

: "${MODE:?}" "${INPUTS_FILE:?}" "${LYCHEE_VERSION:?}"
CONFIG="${CONFIG:-lychee.toml}"
ARGS="${ARGS:-}"
BASE="${BASE:-HEAD^1}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/stdout}"
GITHUB_ENV="${GITHUB_ENV:-/dev/null}"

error() {
    echo "::error::$*"
    exit 1
}

version="${LYCHEE_VERSION#v}"
[[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || error "lychee-version must be a version like 0.24.2, got '${LYCHEE_VERSION}'"

# lychee-action evaluates its args in a shell: allow only plain relative paths.
[[ "${CONFIG}" =~ ^[A-Za-z0-9._][A-Za-z0-9._/-]*$ && "${CONFIG}" != *..* ]] ||
    error "config must be a relative path of letters, digits, '.', '_', '-' and '/', got '${CONFIG}'"

# A changed file name as a lychee input, kept repo-relative (no ./ prefix) so
# exclude-paths regexes match it as they match expanded globs. lychee reads any
# input with glob metacharacters as a glob, so escape them the way
# glob::Pattern::escape does, and escape the same way what lychee would read
# differently: '#' (a comment, even after spaces, which lychee trims), ':' (a
# URL such as docs:a.md), whitespace, a leading '~' (home) and a lone '-' (stdin).
glob_escape() {
    local name="$1" escaped="" char i
    for ((i = 0; i < ${#name}; i++)); do
        char="${name:i:1}"
        case "${char}" in
        # A line break can't be written into a --files-from line: match it with '?'.
        $'\n' | $'\r') escaped+="?" ;;
        '[' | ']' | '*' | '?' | '#' | ':' | [[:space:]]) escaped+="[${char}]" ;;
        *) escaped+="${char}" ;;
        esac
    done
    [[ "${escaped}" != - ]] || escaped="[-]"
    # lychee expands a leading ~ to the home directory before globbing.
    [[ "${escaped}" != "~"* ]] || escaped="[~]${escaped:1}"
    printf '%s' "${escaped}"
}

# Values go to $GITHUB_ENV as NAME=value lines: no line breaks (a second line
# would be a new variable).
plain() {
    [[ "$2" != *$'\n'* && "$2" != *$'\r'* ]] || error "$1 can't contain a line break, got '$2'"
}

globs=()
while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "${line}" ]] || continue
    line="${line#./}"
    # lychee reads these as a comment, stdin, the home directory or a URL instead of a glob.
    [[ "${line}" != [[:space:]#~-]* && "${line//\[:\]/}" != *:* ]] ||
        error "paths entries can't start with '#', '-', '~' or a space, or contain ':' (write [#], [-], [~], [ ], [:]), got '${line}'"
    globs+=("${line}")
done <<<"${PATHS:-}"
((${#globs[@]})) || error "paths must list at least one glob"

root_dir=""
if [[ -n "${ROOT_DIR:-}" ]]; then
    [[ "${ROOT_DIR}" != /* && "/${ROOT_DIR}/" != */../* ]] ||
        error "root-dir must be a path inside the repository, got '${ROOT_DIR}'"
    [[ -d "${ROOT_DIR}" ]] || error "root-dir '${ROOT_DIR}' isn't a directory in the repository"
    # Physical paths, so a symlinked directory can't point lychee outside the checkout.
    # A sentinel keeps trailing newlines in the name, which $(...) would strip.
    root_dir="$(cd -P "${ROOT_DIR}" && pwd -P && echo x)"
    root_dir="${root_dir%$'\n'x}"
    repo_dir="$(pwd -P)"
    [[ "${root_dir}" == "${repo_dir}" || "${root_dir}" == "${repo_dir}"/* ]] ||
        error "root-dir '${ROOT_DIR}' resolves outside the repository (${root_dir})"
    plain root-dir "${root_dir}"
fi

exclude_paths=()
while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "${line}" ]] || continue
    plain exclude-paths "${line}"
    exclude_paths+=("${line}")
done <<<"${EXCLUDE_PATHS:-}"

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
    elif ! git diff --quiet "${BASE}" HEAD -- "${CONFIG}" .lycheeignore; then
        # Added, edited or deleted: the config of every file changes.
        echo "This change edits ${CONFIG} or .lycheeignore; checking every file."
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
        pathspecs+=(":(glob)${glob}")
    done
    # Added, copied, modified, renamed and type-changed (a symlink replaced by a
    # file) files; deleted ones have nothing to check.
    git -c core.quotePath=false diff --name-only --diff-filter=ACMRT -z "${BASE}" HEAD -- "${pathspecs[@]}" |
        while IFS= read -r -d '' file; do
            printf '%s\n' "$(glob_escape "${file}")"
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
# Each value as an environment variable and a "$NAME" reference in args.
env_lines=()
ref() {
    plain "$1" "$3"
    env_lines+=("DEVSECNINJA_LINKS_$2=$3")
    args+=" \"\$DEVSECNINJA_LINKS_$2\""
}
args="--no-progress --hidden --cache --cache-exclude-status 400..=599"
args+=" --config"
ref config CONFIG "${config}"
args+=" --files-from"
ref inputs-file INPUTS "${INPUTS_FILE}"
if [[ -n "${root_dir}" ]]; then
    args+=" --root-dir"
    ref root-dir ROOT_DIR "${root_dir}"
fi
for i in "${!exclude_paths[@]}"; do
    args+=" --exclude-path"
    ref exclude-paths "EXCLUDE_PATH_${i}" "${exclude_paths[i]}"
done
if [[ -n "${ARGS//[[:space:]]/}" ]]; then
    extra="${ARGS//$'\n'/ }"
    args+=" ${extra//$'\r'/ }"
fi

if ((${#env_lines[@]})); then
    printf '%s\n' "${env_lines[@]}" >>"${GITHUB_ENV}"
fi
{
    echo "count=${count}"
    echo "lychee-version=v${version}"
    echo "args=${args}"
} >>"${GITHUB_OUTPUT}"
