#!/usr/bin/env bash
#
# Tests config-sync/files/.lefthook/shared.toml, the lefthook commands that
# config-sync overwrites in every repo, and the config-sync/templates/
# .lefthook.toml template that extends it (README.md there, "Shared hooks").
# lefthook applies extends after the main config, so the shared file must
# leave every repo-owned key unset. The last part checks that merge with the
# pinned lefthook. Offline.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
shared="${repo_root}/config-sync/files/.lefthook/shared.toml"
template="${repo_root}/config-sync/templates/.lefthook.toml"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

for tool in lefthook jq; do
    command -v "${tool}" >/dev/null 2>&1 || fail "${tool} is not installed; run 'mise install'"
done

# Prints "<table>\t<key>" for each key, with an empty table before the first
# header.
toml_keys() {
    awk '
        /^\[/ { table = $0; next }
        /^[a-z_]+ = / { print table "\t" $1 }
    ' "$1"
}

# Prints the command tables ("<hook>.commands.<name>") of a file.
command_tables() {
    grep -oE '^\[[a-z-]+\.commands\.[a-z0-9_-]+\]$' "$1" | tr -d '[]' | sort
}

# Shared file: only command tables, and none of the keys a repo sets to turn a
# shared command off or narrow it.
while IFS=$'\t' read -r table key; do
    [ -n "${table}" ] || fail "shared.toml sets top-level key ${key}; it would override the repo's .lefthook.toml"
    [[ "${table}" =~ ^\[[a-z-]+\.commands\.[a-z0-9_-]+\]$ ]] ||
        fail "shared.toml sets ${key} in ${table}; hook-level options belong to the repo's .lefthook.toml"
    case "${key}" in
    skip | only | exclude | tags)
        fail "shared.toml sets ${key} in ${table}; a repo couldn't set it in its .lefthook.toml"
        ;;
    *) ;;
    esac
done < <(toml_keys "${shared}")
shared_commands="$(command_tables "${shared}")"
[ -n "${shared_commands}" ] || fail "shared.toml has no commands"

# Template: extends the shared file and doesn't redefine its commands, whose
# settings would silently lose to the shared ones.
[ "$(awk -F'\t' '$1 == "" && $2 == "extends" { n++ } END { print n + 0 }' < <(toml_keys "${template}"))" -eq 1 ] ||
    fail "the template must set extends once, before any table"
grep -Fxq 'extends = [".lefthook/shared.toml"]' "${template}" ||
    fail "the template must extend .lefthook/shared.toml"
overlap="$(comm -12 <(echo "${shared_commands}") <(command_tables "${template}"))"
[ -z "${overlap}" ] || fail "the template redefines shared commands: ${overlap//$'\n'/, }"

echo "✓ shared.toml leaves repo-owned keys unset and the template extends it."

# lefthook merge: a repo's .lefthook.toml from the template, plus a skip and an
# exclude on shared commands and a conflicting run, which the shared file wins.
export GIT_CONFIG_GLOBAL="${tmp_dir}/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
git config --global init.defaultBranch main
consumer="${tmp_dir}/consumer"
git init --quiet "${consumer}"
cd "${consumer}"
mkdir .lefthook
cp "${shared}" .lefthook/shared.toml
cp "${template}" .lefthook.toml
cat >>.lefthook.toml <<'EOF'

[pre-commit.commands.shfmt]
skip = true

[pre-commit.commands.shellcheck]
run = "echo repo-run"
exclude = ["vendor/**"]

[commit-msg.commands.repo-check]
run = "echo repo-check"
EOF

merged="${tmp_dir}/merged.json"
lefthook dump --format=json >"${merged}" 2>"${tmp_dir}/log" ||
    fail "lefthook dump failed: $(cat "${tmp_dir}/log")"

shared_json="${tmp_dir}/shared.json"
(
    shared_only="${tmp_dir}/shared-only"
    git init --quiet "${shared_only}"
    cd "${shared_only}"
    cp "${shared}" .lefthook.toml
    lefthook dump --format=json
) >"${shared_json}"

while IFS=. read -r hook _ name; do
    want="$(jq -c --arg h "${hook}" --arg n "${name}" '.[$h].commands[$n].run' "${shared_json}")"
    got="$(jq -c --arg h "${hook}" --arg n "${name}" '.[$h].commands[$n].run' "${merged}")"
    [ "${got}" = "${want}" ] || fail "merged ${hook}.${name}: run ${got}, want the shared ${want}"
done <<<"${shared_commands}"

check() {
    local filter="$1" description="$2"
    jq -e "${filter}" "${merged}" >/dev/null || fail "merged config: ${description}"
}
check '.["pre-commit"].commands.shfmt.skip == true' "the repo's skip = true on shfmt is lost"
check '.["pre-commit"].commands.shellcheck.exclude == ["vendor/**"]' "the repo's exclude on shellcheck is lost"
check '.["pre-commit"].parallel == true' "the template's parallel = true is lost"
check '.["pre-commit"].commands | has("checkov") and has("trivy")' "the template's own commands are lost"
check '.["commit-msg"].commands | has("cocogitto") and has("repo-check")' "commit-msg doesn't merge both files"

# Before config-sync delivers the shared file, the repo's own hooks still run.
rm .lefthook/shared.toml
lefthook dump --format=json >"${merged}" 2>"${tmp_dir}/log" ||
    fail "lefthook fails without .lefthook/shared.toml: $(cat "${tmp_dir}/log")"
check '.["pre-commit"].commands | has("checkov") and (has("dprint") | not)' "without the shared file, the dump is wrong"

echo "✓ lefthook merges shared.toml over the template and keeps the repo's skip and exclude."
