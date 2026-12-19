#!/usr/bin/env bash
#
# Tests scripts/links/, which .github/workflows/links.yml runs: inputs.sh picks
# the changed (or all) files and the lychee arguments, and sync-issue.sh opens,
# updates and closes the one broken-links issue through a stubbed gh.

# Backticks in the expected issue text are Markdown code spans.
# shellcheck disable=SC2016

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
inputs_script="${repo_root}/scripts/links/inputs.sh"
sync_script="${repo_root}/scripts/links/sync-issue.sh"
default_config="${repo_root}/scripts/links/lychee.toml"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

[[ -f "${default_config}" ]] || fail "the shared lychee.toml is missing"

# --- inputs.sh -------------------------------------------------------------

git_() {
    git -C "${work}" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
        -c core.hooksPath=/dev/null -c core.excludesFile=/dev/null "$@" >/dev/null
}

# A repository whose HEAD is a pull request's merge commit: HEAD^1 is the base.
# $1: `edit` or `delete` to have the PR change lychee.toml as well, `ignore` to
# add a .lycheeignore, `shared` to change scripts/links/lychee.toml,
# `typechange` to replace a symlink by a file, `odd` to add oddly named files.
make_repo() {
    work="$(mktemp -d "${tmp_dir}/repo.XXXXXX")"
    git_ init -q -b main
    mkdir -p "${work}/docs" "${work}/src"
    echo "# Readme" >"${work}/README.md"
    echo "old" >"${work}/docs/a.md"
    echo "gone" >"${work}/docs/gone.md"
    echo "accept = [200]" >"${work}/lychee.toml"
    mkdir -p "${work}/scripts/links"
    echo "accept = [200]" >"${work}/scripts/links/lychee.toml"
    ln -s ../README.md "${work}/docs/link.md"
    git_ add -A
    git_ commit -q -m base
    git_ checkout -q -b pr
    echo "new" >"${work}/docs/a.md"
    echo "<a href=x>x</a>" >"${work}/new.html"
    echo "spaces" >"${work}/docs/with space.md"
    echo "brackets" >"${work}/docs/[intro].md"
    echo "data" >"${work}/notes.txt"
    git_ rm -q docs/gone.md
    case "${1:-}" in
    edit) echo "accept = [200, 429]" >"${work}/lychee.toml" ;;
    delete) git_ rm -q lychee.toml ;;
    ignore) echo '^https://example\.org/' >"${work}/.lycheeignore" ;;
    odd) echo "hash" >"${work}/#notes.md" && echo "dash" >"${work}/-" && echo "colon" >"${work}/a:b.md" &&
        echo "space" >"${work}/ #x.md" && echo "newline" >"${work}/nl"$'\n'"x.md" &&
        mkdir "${work}/~" && echo "tilde" >"${work}/~/t.md" ;;
    shared) echo "accept = [200, 429]" >"${work}/scripts/links/lychee.toml" ;;
    typechange) rm "${work}/docs/link.md" && echo "now a file" >"${work}/docs/link.md" ;;
    *) ;;
    esac
    git_ add -A
    git_ commit -q -m change
    git_ checkout -q main
    git_ merge -q --no-ff -m merge pr
}

# Runs inputs.sh in $work with MODE $1; extra env as further arguments.
inputs() {
    out="$(mktemp "${tmp_dir}/out.XXXXXX")"
    list="$(mktemp "${tmp_dir}/list.XXXXXX")"
    envf="$(mktemp "${tmp_dir}/env.XXXXXX")"
    (cd "${work}" && env MODE="$1" INPUTS_FILE="${list}" GITHUB_OUTPUT="${out}" GITHUB_ENV="${envf}" LYCHEE_VERSION=1.2.3 \
        PATHS=$'**/*.md\n**/*.html' "${@:2}" bash "${inputs_script}") >"${tmp_dir}/log" 2>&1 ||
        fail "inputs.sh failed:"$'\n'"$(cat "${tmp_dir}/log")"
}

output() {
    sed -n "s/^$1=//p" "${out}"
}

# The lychee arguments as lychee-action passes them: `eval lychee ... ${ARGS}`
# (unquoted, so split and globbed in the checkout) with $GITHUB_ENV exported.
# Prints one argument per line.
words() {
    (
        while IFS= read -r line; do export "${line%%=*}=${line#*=}"; done <"${envf}"
        cd "${work}"
        local args words
        args="$(output args)"
        eval "words=(${args})"
        printf '%s\n' "${words[@]}"
    )
}

has_words() {
    local got
    got="$(words | tr '\n' ' ')"
    [[ " ${got}" == *" $1 "* ]] || fail "lychee arguments: want '$1' in '${got}'"
}

expect_list() {
    local want
    want="$(printf '%s\n' "$@")"
    [[ "$(cat "${list}")" == "${want}" ]] || fail "inputs: want"$'\n'"${want}"$'\n'"got"$'\n'"$(cat "${list}")"
}

make_repo
inputs changed CONFIG=missing.toml
# Glob metacharacters in a changed name are escaped, so lychee checks exactly that file.
expect_list "docs/[[]intro[]].md" "docs/a.md" "docs/with[ ]space.md" "new.html"
[[ "$(output count)" == 4 ]] || fail "count: want 4, got $(output count)"
[[ "$(output lychee-version)" == v1.2.3 ]] || fail "lychee-version must get a v prefix, got $(output lychee-version)"
has_words "--config ${default_config}"
has_words "--files-from ${list}"
has_words "--hidden"
has_words "--cache --cache-exclude-status 400..=599"
# lychee-action globs the unquoted args: they must hold no value, only "$VAR" references.
[[ "$(output args)" =~ ^[A-Za-z0-9\ ._=\"\$-]+$ ]] || fail "args must hold no glob characters or quotes: $(output args)"

# The repository's config is used; unchanged, it keeps the check to changed files.
inputs changed ARGS=$'--root-dir /w\n--verbose'
expect_list "docs/[[]intro[]].md" "docs/a.md" "docs/with[ ]space.md" "new.html"
has_words "--config lychee.toml"
[[ "$(output args)" == *" --root-dir /w --verbose" ]] || fail "extra args must be appended: $(output args)"

# Narrower paths, with a ./ prefix like lychee globs.
inputs changed PATHS='./docs/*.md'
expect_list "docs/[[]intro[]].md" "docs/a.md" "docs/with[ ]space.md"

# A config path with a leading dot is fine.
mkdir -p "${work}/.github" && echo "accept = [200]" >"${work}/.github/lychee.toml"
inputs changed CONFIG=.github/lychee.toml
has_words "--config .github/lychee.toml"

# Nothing to check.
inputs changed PATHS='**/*.rst'
[[ "$(output count)" == 0 && ! -s "${list}" ]] || fail "no matching change must give count 0"

# A config change checks every file, and so does deleting the config.
make_repo delete
inputs changed
expect_list "**/*.md" "**/*.html"
has_words "--config ${default_config}"
make_repo edit
inputs changed
expect_list "**/*.md" "**/*.html"

# In DevSecNinja/.github, a change to the shared config checks every file when it applies.
make_repo shared
inputs changed CONFIG=missing.toml
expect_list "**/*.md" "**/*.html"
inputs changed
expect_list "docs/[[]intro[]].md" "docs/a.md" "docs/with[ ]space.md" "new.html"

# A symlink replaced by a file is a changed file.
make_repo typechange
inputs changed
expect_list "docs/[[]intro[]].md" "docs/a.md" "docs/link.md" "docs/with[ ]space.md" "new.html"

# All mode lists the globs as given.
inputs all PATHS=$'  ./**/*.md\n\nsrc/data/grip.json  '
expect_list "**/*.md" "src/data/grip.json"
[[ "$(output count)" == 2 ]] || fail "all mode: want count 2, got $(output count)"

# .lycheeignore holds the URL excludes, so changing it checks every file.
make_repo ignore
inputs changed
expect_list "**/*.md" "**/*.html"

# A leading '#' (a --files-from comment) or a lone '-' (stdin) is escaped, not prefixed.
make_repo odd
inputs changed PATHS='[~]/*.md'
expect_list "[~]/t.md"
inputs changed PATHS='*'
expect_list "[ ][#]x.md" "[#]notes.md" "[-]" "a[:]b.md" "new.html" "nl?x.md" "notes.txt"

# The documented [:] escape is accepted in paths.
inputs all PATHS='a[:]b.md'
expect_list "a[:]b.md"

# Line breaks never reach the one-line args output (a second line would be a new record).
inputs all ARGS=$'--verbose\r\nargs=--version'
[[ "$(grep -c '^args=' "${out}")" == 1 && "$(output args)" != *$'\r'* ]] ||
    fail "ARGS line breaks must be flattened: $(cat -A "${out}")"

# root-dir resolves to an absolute directory; exclude-paths become one --exclude-path each.
mkdir -p "${work}/static"
inputs all ROOT_DIR=static EXCLUDE_PATHS=$'  ^services/[^/]+/README\\.md$\n\n(^|/)vendor/  '
has_words "--root-dir $(cd "${work}/static" && pwd)"
has_words '--exclude-path ^services/[^/]+/README\.md$ --exclude-path (^|/)vendor/'
inputs all ROOT_DIR=.
has_words "--root-dir $(cd "${work}" && pwd)"

# Without the base commit (shallow checkout) every file is checked.
inputs changed BASE=0000000000000000000000000000000000000000
expect_list "**/*.md" "**/*.html"

rejects() {
    if (cd "${work}" && env MODE=all INPUTS_FILE="${tmp_dir}/x" GITHUB_OUTPUT=/dev/null GITHUB_ENV=/dev/null LYCHEE_VERSION=1.2.3 \
        PATHS='**/*.md' "$@" bash "${inputs_script}") >/dev/null 2>&1; then
        fail "inputs.sh must reject $*"
    fi
}
rejects LYCHEE_VERSION=latest
rejects CONFIG=../lychee.toml
rejects "CONFIG=a'b.toml"
rejects CONFIG=/etc/lychee.toml
rejects PATHS=' '
rejects PATHS='--dump'
rejects MODE=some
rejects ROOT_DIR=/tmp
rejects ROOT_DIR=../x
rejects ROOT_DIR=docs/../..
rejects ROOT_DIR=missing-dir
rejects PATHS='./#x.md'
rejects PATHS='./-'
rejects PATHS='docs:a.md'
rejects PATHS='./ #x.md'
rejects PATHS='./~/*.md'
ln -s /tmp "${work}/outside"
rejects ROOT_DIR=outside
mkdir "${work}/inside"$'\n''args=--version' && ln -s "inside"$'\n''args=--version' "${work}/linked"
rejects ROOT_DIR=linked
mkdir "${work}/safe"$'\n' "${work}/safe" && ln -s "safe"$'\n' "${work}/trailing"
rejects ROOT_DIR=trailing
rejects EXCLUDE_PATHS=$'a\rb'

# --- sync-issue.sh ---------------------------------------------------------

# A gh stub. Reads print $GH_ISSUES (the open issues), $GH_HAS_ISSUES and the
# default branch main (or fail with $GH_API_FAIL=1); the
# label lookup succeeds when $GH_LABEL_EXISTS is 1. Every write is appended to
# $GH_CALLS (arguments joined by "|"), followed by the --body-file content.
stub_bin="${tmp_dir}/bin"
mkdir -p "${stub_bin}"
cat >"${stub_bin}/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
"api repos/o/r --jq [.has_issues, .default_branch] | @tsv")
    [ "${GH_API_FAIL:-0}" = 1 ] && exit 1
    printf '%s\tmain\n' "${GH_HAS_ISSUES:-true}"
    exit 0
    ;;
"api --paginate repos/"*"/issues?"*) printf '%s\n' "${GH_ISSUES}"; exit 0 ;;
"api repos/"*"/labels/"*) [ "${GH_LABEL_EXISTS}" = 1 ]; exit ;;
"api "*) echo "unexpected gh $*" >&2; exit 1 ;;
esac
(
    IFS='|'
    printf '%s\n' "$*"
) >>"${GH_CALLS}"
prev=""
for arg in "$@"; do
    [ "${prev}" = "--body-file" ] && cat "${arg}" >>"${GH_CALLS}"
    prev="${arg}"
done
[ "$1 $2" = "issue create" ] && echo "https://github.com/o/r/issues/9"
exit 0
EOF
chmod +x "${stub_bin}/gh"

report="${tmp_dir}/out.md"
printf '# Summary\n\n## Errors per input\n\n* [404] <https://broken.invalid/a>\n' >"${report}"
MARKED='[{"number":4,"body":"<!-- broken-links -->\nold"}]'
OTHER='[{"number":5,"body":"no marker"},{"number":6,"pull_request":{},"body":"<!-- broken-links -->"}]'

# Runs sync-issue.sh with exit code $1, open issues $2 (JSON) and label
# existence $3; extra env as further arguments. Sets $case_dir.
sync() {
    case_dir="$(mktemp -d "${tmp_dir}/case.XXXXXX")"
    : >"${case_dir}/calls"
    env PATH="${stub_bin}:${PATH}" GH_CALLS="${case_dir}/calls" GH_ISSUES="$2" GH_LABEL_EXISTS="$3" \
        GH_REPO=o/r EXIT_CODE="$1" REPORT="${report}" RUN_URL=https://github.com/o/r/actions/runs/42 \
        "${@:4}" bash "${sync_script}" >"${case_dir}/stdout" 2>&1
}

has() {
    grep -Fq -- "$1" "${case_dir}/calls" || fail "expected '$1' in gh calls:"$'\n'"$(cat "${case_dir}/calls")"
}

hasnt() {
    ! grep -Fq -- "$1" "${case_dir}/calls" || fail "unexpected '$1' in gh calls:"$'\n'"$(cat "${case_dir}/calls")"
}

no_writes() {
    [[ ! -s "${case_dir}/calls" ]] || fail "$1 must write nothing:"$'\n'"$(cat "${case_dir}/calls")"
}

sync 2 "${OTHER}" 0 || fail "broken links must not fail the step"
has "label|create|broken-links"
has "issue|create|--title|Broken links found by the link check|--label|broken-links"
has "<!-- broken-links -->"
has "Last checked by [this run](https://github.com/o/r/actions/runs/42)."
has "* [404] <https://broken.invalid/a>"
has "start from a copy of the [shared config]"
hasnt "truncated"

sync 2 "${MARKED}" 1 || fail "an update must not fail"
has "issue|edit|4|--body-file"
has "* [404] <https://broken.invalid/a>"
hasnt "issue|create"
hasnt "label|create"

sync 2 "${MARKED}" 1 MAX_REPORT=20 || fail "a long report must not fail"
has "# Summary"
hasnt "broken.invalid"
has "_The report is truncated; the run has the full report._"

sync 0 "${MARKED}" 1 || fail "a clean run must not fail"
has "issue|close|4|--reason|completed|--comment|Every link passes again: [run](https://github.com/o/r/actions/runs/42)."

sync 0 "${OTHER}" 1 || fail "a clean run without an issue must not fail"
no_writes "a clean run without an issue"

if sync 1 "${MARKED}" 1; then
    fail "a lychee error must fail the step"
fi
no_writes "a lychee error"

# Exit code 2 without a report summary is a bad argument, not broken links.
printf '[Full Github Actions output](https://github.com/o/r/actions/runs/42)\n' >"${tmp_dir}/empty.md"
if sync 2 "${MARKED}" 1 REPORT="${tmp_dir}/empty.md"; then
    fail "exit code 2 without a report summary must fail the step"
fi
no_writes "exit code 2 without a report summary"

sync 2 '[]' 0 GH_HAS_ISSUES=false || fail "a repo without issues must not fail"
no_writes "a repo without issues"
grep -Fq "Issues are off" "${case_dir}/stdout" || fail "a repo without issues must say so"

sync 2 "${MARKED}" 1 REF_NAME=feature || fail "a run on another branch must not fail"
no_writes "a run on another branch"
sync 2 "${MARKED}" 1 REF_NAME=main || fail "a run on the default branch must not fail"
has "issue|edit|4|--body-file"

if sync 2 '[]' 0 GH_API_FAIL=1; then
    fail "a failed repository lookup must fail the step"
fi
no_writes "a failed repository lookup"

if sync 2 '[]' 1 LABEL='Bad Label'; then
    fail "an invalid label must fail"
fi

# Label Sync deletes labels the org-wide base doesn't declare; the issue is found by its label.
labels_base="${repo_root}/config-sync/files/.github/labels-base.yaml"
color="$(sed -n 's/.*gh label create "${LABEL}" --color \([0-9a-f]*\).*/\1/p' "${sync_script}")"
grep -Fqx -- "  color: \"${color}\"" < <(grep -A1 -x -- '- name: broken-links' "${labels_base}") ||
    fail "labels-base.yaml must declare broken-links with color ${color}, as sync-issue.sh creates it"

echo "✓ links: inputs.sh picks the changed files and sync-issue.sh keeps one broken-links issue."
