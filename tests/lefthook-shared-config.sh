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

[pre-commit.commands.repo-lint]
run = "echo repo-lint"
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
check '.["pre-commit"].commands | has("repo-lint")' "the repo's own pre-commit commands are lost"
check '.["commit-msg"].commands | has("cocogitto") and has("repo-check")' "commit-msg doesn't merge both files"

echo "✓ lefthook merges shared.toml over the template and keeps the repo's skip and exclude."

# The shared commit-msg hook accepts a Conventional Commit with Git's comment
# lines and rejects anything else.
command -v cog >/dev/null 2>&1 || fail "cog is not installed; run 'mise install'"
# The hook runs `mise exec -- cog`, which resolves tools from this directory's
# config, so the consumer pins cocogitto like the repository does.
printf '[tools]\n%s\n' "$(grep -m1 -E '^cocogitto = ' "${repo_root}/.mise.toml")" >.mise.toml
export MISE_TRUSTED_CONFIG_PATHS="${consumer}"
# cog reads the author from the repository's Git config (libgit2 ignores
# GIT_CONFIG_GLOBAL), and a CI runner has no identity.
git config user.name test
git config user.email test@example.invalid
msg_dir="${tmp_dir}/git-dir"
mkdir -p "${msg_dir}"
cat >.lefthook.toml <<'EOF'
extends = [".lefthook/shared.toml"]
EOF
printf 'feat(x): add y\n\n# Please enter the commit message for your changes.\n' >"${msg_dir}/COMMIT_EDITMSG"
lefthook run commit-msg "${msg_dir}/COMMIT_EDITMSG" >"${tmp_dir}/log" 2>&1 ||
    fail "commit-msg rejects a valid message: $(cat "${tmp_dir}/log")"
printf 'not conventional\n' >"${msg_dir}/COMMIT_EDITMSG"
if lefthook run commit-msg "${msg_dir}/COMMIT_EDITMSG" >"${tmp_dir}/log" 2>&1; then
    fail "commit-msg accepts a message that isn't a Conventional Commit"
fi
# A message that looks like an option is still checked as a message.
printf -- '--help\n' >"${msg_dir}/COMMIT_EDITMSG"
if lefthook run commit-msg "${msg_dir}/COMMIT_EDITMSG" >"${tmp_dir}/log" 2>&1; then
    fail "commit-msg accepts the message --help (read as cog's option)"
fi

echo "✓ The shared commit-msg hook checks the message with cocogitto."

# Before config-sync delivers the shared file, lefthook skips the missing
# extends file and the repo's own commands still run.
rm .lefthook/shared.toml
cat >.lefthook.toml <<'EOF'
extends = [".lefthook/shared.toml"]

[pre-commit.commands.repo-own]
run = "echo repo-own"
EOF
touch staged.txt
git add staged.txt
lefthook run pre-commit >"${tmp_dir}/log" 2>&1 ||
    fail "lefthook fails without .lefthook/shared.toml: $(cat "${tmp_dir}/log")"
grep -q "repo-own" "${tmp_dir}/log" || fail "without the shared file, the repo's own command didn't run"

# A skip-only (or exclude-only) table for a shared command has no run without
# the shared file, so lefthook fails until the sync lands (README: adopt only
# after the sync PR has merged).
printf '\n[pre-commit.commands.shfmt]\nskip = true\n' >>.lefthook.toml
if lefthook run pre-commit >"${tmp_dir}/log" 2>&1; then
    fail "lefthook now accepts a skip-only table without the shared file; update the README note"
fi
grep -q "must be provided" "${tmp_dir}/log" || fail "unexpected lefthook error: $(cat "${tmp_dir}/log")"

echo "✓ Without the shared file the repo's own hooks run, and a skip-only table fails as documented."
