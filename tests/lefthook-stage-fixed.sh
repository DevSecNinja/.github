#!/usr/bin/env bash
#
# Tests config-sync/files/scripts/lefthook-stage-fixed.sh, which the formatter
# hooks in config-sync/files/.lefthook/shared.toml run (config-sync/templates/
# README.md, "Formatter hooks and stage_fixed"), and the hook settings it relies
# on in that file and in the config-sync/templates/.lefthook.toml template.
# Offline except for dprint's plugin download and the bash:3.2 image, which
# needs docker or podman (required in CI, skipped locally without one); the
# formatters come from mise.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="${repo_root}/config-sync/files/scripts/lefthook-stage-fixed.sh"
hook_configs=(
    "${repo_root}/config-sync/files/.lefthook/shared.toml"
    "${repo_root}/config-sync/templates/.lefthook.toml"
)
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

for tool in dprint yamlfmt shfmt shellcheck yamllint; do
    command -v "${tool}" >/dev/null 2>&1 || fail "${tool} is not installed; run 'mise install'"
done

export GIT_CONFIG_GLOBAL="${tmp_dir}/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
git config --global init.defaultBranch main

work="${tmp_dir}/work"
git init --quiet "${work}"
cd "${work}"

# The stub formatter records each argument on its own line.
stub="${tmp_dir}/stub"
cat >"${stub}" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${STUB_ARGS}"
exit "${STUB_EXIT:-0}"
EOF
chmod +x "${stub}"
export STUB_ARGS="${tmp_dir}/args"

# Runs the script with the stub; sets ${status} and ${output} (stderr).
run_script() {
    rm -f "${STUB_ARGS}"
    status=0
    output="$(bash "${script}" "${stub} --flag --" "$@" 2>&1 >/dev/null)" || status=$?
}

expect() {
    local case_name="$1" want="$2"
    [ "${status}" -eq "${want}" ] ||
        fail "${case_name}: exit status ${status}, want ${want}; output: ${output}"
}

# Ordinary paths, including a space and a leading dash, reach the command
# after its own arguments, each as one argument.
touch README.md "a b.md" -- "-x.md"
git add -- README.md "a b.md" "-x.md"
run_script README.md "a b.md" "-x.md"
expect "ordinary paths" 0
[ "$(cat "${STUB_ARGS}")" = $'--flag\n--\nREADME.md\na b.md\n-x.md' ] ||
    fail "ordinary paths: unexpected args: $(cat "${STUB_ARGS}")"

# Pathspec syntax: fail before the formatter runs, naming the path.
for path in 'docs/a[1].md' 'a*.md' 'a?.md' ':top.md' 'a\b.md'; do
    run_script README.md "${path}"
    expect "pathspec ${path}" 1
    [ ! -e "${STUB_ARGS}" ] || fail "pathspec ${path}: the formatter ran"
    grep -Fq "rename ${path}:" <<<"${output}" || fail "pathspec ${path}: unclear message: ${output}"
done

# Symlinks: an index entry with mode 120000 is left out, whatever the working
# tree holds. A core.symlinks=false checkout has a plain file there.
printf 'README.md' >link.md
target_blob="$(git hash-object -w link.md)"
git update-index --add --cacheinfo "120000,${target_blob},link.md"
run_script README.md link.md
expect "symlink" 0
[ "$(cat "${STUB_ARGS}")" = $'--flag\n--\nREADME.md' ] ||
    fail "symlink: link.md reached the formatter: $(cat "${STUB_ARGS}")"

# A staged regular file replaced by an unstaged symlink is left out too: the
# formatter would follow it and rewrite its target, here outside the repo.
echo "staged" >swapped.md
git add swapped.md
echo "outside" >"${tmp_dir}/outside.md"
rm swapped.md
ln -s "${tmp_dir}/outside.md" swapped.md
run_script README.md swapped.md
expect "worktree symlink" 0
[ "$(cat "${STUB_ARGS}")" = $'--flag\n--\nREADME.md' ] ||
    fail "worktree symlink: swapped.md reached the formatter: $(cat "${STUB_ARGS}")"

# The same through a parent directory replaced by a symlink.
mkdir sub
echo "staged" >sub/inner.md
git add sub/inner.md
mkdir "${tmp_dir}/outside-dir"
echo "outside" >"${tmp_dir}/outside-dir/inner.md"
rm -r sub
ln -s "${tmp_dir}/outside-dir" sub
run_script README.md sub/inner.md
expect "symlinked parent directory" 0
[ "$(cat "${STUB_ARGS}")" = $'--flag\n--\nREADME.md' ] ||
    fail "symlinked parent directory: sub/inner.md reached the formatter: $(cat "${STUB_ARGS}")"

# Nothing left to format: dprint and yamlfmt would format the whole repo.
run_script link.md
expect "only a symlink" 0
[ ! -e "${STUB_ARGS}" ] || fail "only a symlink: the formatter ran"
run_script
expect "no paths" 0
[ ! -e "${STUB_ARGS}" ] || fail "no paths: the formatter ran"

# The formatter's exit status is the hook's.
STUB_EXIT=3 run_script README.md
expect "formatter failure" 3

status=0
bash "${script}" " " README.md 2>/dev/null || status=$?
[ "${status}" -eq 2 ] || fail "an empty command must fail with usage (exit ${status})"

echo "✓ lefthook-stage-fixed.sh rejects pathspec syntax, leaves out symlinks and passes the rest."

# macOS ships Bash 3.2 as /bin/bash, and the hooks run the script with `bash`.
# Static check: none of the Bash 4+ constructs that 3.2 rejects.
if grep -nE 'declare -[aA]*A|local -[a-zA-Z]*[An]|mapfile|readarray|\$\{[a-zA-Z_]+(,,|\^\^)|coproc|\|&|&>>' "${script}"; then
    fail "lefthook-stage-fixed.sh uses Bash 4+ syntax; it must run under the Bash 3.2 that macOS ships"
fi

# Runtime check: the same cases under Bash 3.2.57 in a container, with stub git
# and formatter so the image needs nothing installed. Bash 3.2.57 is the final
# 3.2 release and the alpine3.22 variant is no longer rebuilt. The versioning
# keeps Renovate on that line instead of offering Bash 5.
# renovate: datasource=docker depName=docker.io/library/bash versioning=regex:^(?<major>3)\.(?<minor>2)\.(?<patch>\d+)(?<compatibility>-alpine3\.22)$
bash32_image="docker.io/library/bash:3.2.57-alpine3.22@sha256:2556c2da19c32c1614d318645c73a7bf64d38be21cf69e98e3ca51f053983719"
# podman rejects a tag plus a digest, so run the digest alone.
bash32_ref="${bash32_image%%:*}@${bash32_image##*@}"
runtime=""
for candidate in docker podman; do
    if command -v "${candidate}" >/dev/null 2>&1 && "${candidate}" info >/dev/null 2>&1; then
        runtime="${candidate}"
        break
    fi
done
if [ -z "${runtime}" ]; then
    [ -z "${CI:-}" ] || fail "CI needs docker or podman to run lefthook-stage-fixed.sh under Bash 3.2"
    echo "! Skipped the Bash 3.2 run: no docker or podman (CI runs it)."
else
    b32="${tmp_dir}/bash32"
    mkdir -p "${b32}/bin"
    cp "${script}" "${b32}/stage-fixed.sh"
    # git ls-files --stage -z output: a regular file and a symlink, and a
    # regular file alone, which leaves the symlink list empty (the set -u case).
    printf '%s\0' "100644 $(printf '%040d' 1) 0"$'\t'README.md \
        "120000 $(printf '%040d' 2) 0"$'\t'link.md >"${b32}/ls-files"
    printf '%s\0' "100644 $(printf '%040d' 1) 0"$'\t'README.md >"${b32}/ls-files-regular"
    cat >"${b32}/bin/git" <<'EOF'
#!/bin/sh
cat "/t/${LS_FILES:-ls-files}"
EOF
    cat >"${b32}/bin/fmt" <<'EOF'
#!/bin/sh
for a in "$@"; do printf '%s\n' "$a"; done >/t/args
EOF
    chmod +x "${b32}/bin/git" "${b32}/bin/fmt"
    cat >"${b32}/cases.sh" <<'EOF'
set -u
fail() { echo "bash ${BASH_VERSION}: $*"; exit 1; }
run() { rm -f /t/args; status=0; bash /t/stage-fixed.sh "fmt --" "$@" 2>/t/err || status=$?; }
case "${BASH_VERSION}" in 3.2.*) ;; *) fail "not Bash 3.2" ;; esac
run README.md "a b.md" link.md
[ "${status}" -eq 0 ] || fail "ordinary paths: exit ${status}: $(cat /t/err)"
[ "$(cat /t/args)" = "$(printf -- '--\nREADME.md\na b.md')" ] || fail "ordinary paths: $(cat /t/args)"
export LS_FILES=ls-files-regular
run README.md
[ "${status}" -eq 0 ] || fail "no symlinks: exit ${status}: $(cat /t/err)"
[ "$(cat /t/args)" = "$(printf -- '--\nREADME.md')" ] || fail "no symlinks: $(cat /t/args)"
unset LS_FILES
run link.md
[ "${status}" -eq 0 ] && [ ! -e /t/args ] || fail "only a symlink: exit ${status}, formatter ran: $(cat /t/args 2>&1)"
run
[ "${status}" -eq 0 ] && [ ! -e /t/args ] || fail "no paths: exit ${status}"
run README.md 'a[1].md'
[ "${status}" -eq 1 ] && [ ! -e /t/args ] || fail "pathspec: exit ${status}"
grep -q 'rename a\[1\].md:' /t/err || fail "pathspec: $(cat /t/err)"
echo ok
EOF
    # stdout carries only the cases' result; an image pull on a cold cache
    # writes its progress to stderr.
    result="$("${runtime}" run --rm --network none -v "${b32}:/t" -e PATH=/t/bin:/usr/local/bin:/usr/bin:/bin \
        "${bash32_ref}" bash /t/cases.sh 2>"${tmp_dir}/bash32.err")" ||
        fail "Bash 3.2 run failed: ${result} $(cat "${tmp_dir}/bash32.err")"
    [ "${result}" = "ok" ] || fail "Bash 3.2 run: ${result} $(cat "${tmp_dir}/bash32.err")"
    echo "✓ lefthook-stage-fixed.sh runs under Bash 3.2 (${runtime})."
fi

# Shared hooks and template: every stage_fixed command runs through the script,
# so none of them re-stages a pathspec pattern or a symlink.
# Prints "<name>\t<key> = <value>" for each line of each command table.
template_lines() {
    awk '
        FNR == 1 { name = "" }
        /^\[/ { name = ""; if (match($0, /^\[pre-commit\.commands\.[^]]+\]$/)) name = substr($0, 22, RLENGTH - 22); next }
        name != "" && /^[a-z_]+ = / { print name "\t" $0 }
    ' "${hook_configs[@]}"
}

# Prints the value of key $2 in command table $1.
template_value() {
    template_lines | awk -F'\t' -v n="$1" -v k="$2 = " '$1 == n && index($2, k) == 1 { print substr($2, length(k) + 1) }'
}

wrapper_prefix="\"bash scripts/lefthook-stage-fixed.sh '"
stage_fixed_names="$(template_lines | awk -F'\t' '$2 == "stage_fixed = true" { print $1 }')"
[ -n "${stage_fixed_names}" ] || fail "template: no stage_fixed commands found"
while read -r name; do
    [[ "$(template_value "${name}" run)" == "${wrapper_prefix}"* ]] ||
        fail "template: ${name} has stage_fixed but doesn't run through scripts/lefthook-stage-fixed.sh"
done <<<"${stage_fixed_names}"
grep -Fqx "dprint" <<<"${stage_fixed_names}" || fail "template: dprint must set stage_fixed = true"
[ "$(template_value dprint run)" = "${wrapper_prefix}mise exec -- dprint fmt --allow-no-files --' {staged_files}\"" ] ||
    fail "template: dprint must pass --allow-no-files and -- before the paths"

# lefthook's "**/" needs a directory, so "**/*.md" alone skips README.md. A
# root pattern passes files such as -x.sh, so the command needs "--" first.
while IFS=$'\t' read -r name line; do
    while read -r pattern; do
        grep -Fq "\"${pattern#\*\*/}\"" <<<"${line}" ||
            fail "template: ${name} glob has ${pattern} but not ${pattern#\*\*/} for root files"
    done < <(grep -oE '"\*\*/[^"/]+"' <<<"${line}" | tr -d '"')
    grep -qv / < <(grep -oE '"[^"]*"' <<<"${line}") || continue
    run_value="$(template_value "${name}" run)"
    [[ "${run_value}" == "${wrapper_prefix}"* || "${run_value}" != *"{staged_files}"* ||
        "${run_value}" == *' -- {staged_files}"' ]] ||
        fail "template: ${name} globs root files but doesn't pass -- before {staged_files}"
done < <(template_lines | awk -F'\t' 'index($2, "glob = ") == 1')

echo "✓ Shared hooks and template: stage_fixed commands use the script and globs cover root files."

# Each template formatter command accepts "--" and paths through the script.
# The tools come from PATH here, not from `mise exec`.
consumer="${tmp_dir}/consumer"
git init --quiet "${consumer}"
cd "${consumer}"
cp "${repo_root}/config-sync/files/dprint.json" "${repo_root}/config-sync/files/.yamlfmt.yaml" .
printf '# Title\n\n|a|b|\n|-|-|\n|1|2|\n' >-x.md
printf '# Changes\n\n|a|b|\n|-|-|\n' >CHANGELOG.md
printf -- '---\nkey:   value\n' >-x.yaml
printf '#!/usr/bin/env bash\nif true;then\necho x\nfi\n' >-x.sh
git add -- -x.md CHANGELOG.md -x.yaml -x.sh

run_template() {
    local name="$1" command
    shift
    command="$(template_value "${name}" run)"
    command="${command#"${wrapper_prefix}"}"
    command="${command%"' {staged_files}\""}"
    bash "${script}" "${command#mise exec -- }" "$@" >"${tmp_dir}/log" 2>&1 ||
        fail "template ${name} failed on $*: $(cat "${tmp_dir}/log")"
}

run_template dprint -x.md
grep -Fq '| a | b |' -- -x.md || fail "dprint: -x.md was not formatted: $(cat -- -x.md)"
run_template dprint CHANGELOG.md
grep -Fq '|a|b|' CHANGELOG.md || fail "dprint: the excluded CHANGELOG.md was formatted"
run_template format-yaml -x.yaml
grep -Fxq 'key: value' -- -x.yaml || fail "yamlfmt: -x.yaml was not formatted: $(cat -- -x.yaml)"
run_template shfmt -x.sh
grep -Fxq 'if true; then' -- -x.sh || fail "shfmt: -x.sh was not formatted: $(cat -- -x.sh)"

echo "✓ dprint, yamlfmt and shfmt run through the script with the template's arguments."

# The linters take the formatted root files as paths, not options.
run_linter() {
    local name="$1" run_value
    local -a command
    shift
    run_value="$(template_value "${name}" run)"
    run_value="${run_value#\"mise exec -- }"
    read -r -a command <<<"${run_value% \{staged_files\}\"}"
    "${command[@]}" "$@" >"${tmp_dir}/log" 2>&1 ||
        fail "template ${name} failed on $*: $(cat "${tmp_dir}/log")"
}

cp "${repo_root}/config-sync/files/.yamllint.yaml" "${repo_root}/config-sync/files/.shellcheckrc" .
run_linter shellcheck -x.sh
run_linter yamllint -x.yaml

echo "✓ shellcheck and yamllint read root files that start with a dash."
