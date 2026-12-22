#!/usr/bin/env bash
#
# Tests config-sync/files/scripts/lefthook-stage-fixed.sh, which the formatter
# hooks in config-sync/files/.lefthook/shared.toml run (config-sync/templates/
# README.md, "Formatter hooks and stage_fixed"), and the hook settings it relies
# on in that file and in the config-sync/templates/.lefthook.toml template.
# Offline except for dprint's plugin download; the formatters come from mise.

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
