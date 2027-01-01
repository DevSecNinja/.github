#!/usr/bin/env bash
#
# Tests scripts/config-sync/ensure-label.sh and enable-auto-merge.sh, which
# .github/workflows/config-sync.yml runs around opening the sync PR (#537),
# the templates that scripts/config-sync/sync-files.sh skips, and its
# .gitattributes and .lefthook.toml bootstraps and their checks. The rest of
# sync-files.sh is covered by tests/config-sync-renovate-stub.sh and
# tests/config-sync-ai-toolkit-instructions.sh.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="${repo_root}/scripts/config-sync/ensure-label.sh"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

bin="${tmp_dir}/bin"
mkdir -p "${bin}"
cat >"${bin}/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${CALLS}"
[ -z "${GH_FAIL:-}" ]
EOF
chmod +x "${bin}/gh"

run() {
    rm -f "${tmp_dir}/calls"
    env PATH="${bin}:${PATH}" CALLS="${tmp_dir}/calls" "$@" bash "${script}" >"${tmp_dir}/log" 2>&1
}

run || fail "creating the label failed: $(cat "${tmp_dir}/log")"
[ "$(cat "${tmp_dir}/calls")" = 'label create config-sync --color 0075ca --description Automated config sync PR --force' ] ||
    fail "unexpected gh call: $(cat "${tmp_dir}/calls")"
[ ! -s "${tmp_dir}/log" ] || fail "a created label must not warn: $(cat "${tmp_dir}/log")"

run GH_FAIL=1 || fail "a label that cannot be created must not fail the sync"
grep -Fq "::warning::Could not create/update config-sync label" "${tmp_dir}/log" ||
    fail "a label that cannot be created must warn"

echo "✓ config-sync: ensure-label.sh creates the label and only warns when it can't."

# enable-auto-merge.sh arms auto-merge through GraphQL only where the base
# branch requires status checks, and never fails the sync: anything else only
# gets a notice or a warning.
auto_merge_script="${repo_root}/scripts/config-sync/enable-auto-merge.sh"
cat >"${bin}/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${CALLS}"
case "$1 $2" in
"pr view") echo "PR_node main" ;;
"api repos/owner/repo/rules/branches/"*) echo "${RULE_CHECKS:-1}" ;;
"api repos/owner/repo/branches/"*) echo "${CLASSIC_CHECKS:-0}" ;;
"api graphql")
    [ -z "${GH_API_ERROR:-}" ] && exit 0
    echo "${GH_API_ERROR}" >&2
    exit 1
    ;;
*) exit 1 ;;
esac
EOF

auto_merge() {
    rm -f "${tmp_dir}/calls"
    env PATH="${bin}:${PATH}" CALLS="${tmp_dir}/calls" GH_REPO=owner/repo PR_NUMBER=42 "$@" \
        bash "${auto_merge_script}" >"${tmp_dir}/log" 2>&1
}
calls() { tr '\n' ' ' <"${tmp_dir}/calls"; }
armed() { grep -q 'enablePullRequestAutoMerge' <(calls); }
noticed() { grep -Fq '::notice title=Config sync PR not auto-merged::' "${tmp_dir}/log"; }

auto_merge || fail "arming auto-merge failed: $(cat "${tmp_dir}/log")"
grep -q 'enablePullRequestAutoMerge.*mergeMethod: SQUASH' <(calls) ||
    fail "auto-merge must be armed as squash through GraphQL: $(calls)"
grep -Fq -- '-f id=PR_node' "${tmp_dir}/calls" || fail "the mutation must target the PR node id: $(calls)"
if grep -Eq '^pr merge' "${tmp_dir}/calls"; then
    fail "gh pr merge merges a mergeable PR at once; arm auto-merge only"
fi
! grep -Eq '::(notice|warning)' "${tmp_dir}/log" || fail "an armed auto-merge must not notice or warn: $(cat "${tmp_dir}/log")"

auto_merge RULE_CHECKS=0 CLASSIC_CHECKS=2 || fail "classic protection must not fail the sync"
armed || fail "required checks from classic branch protection must arm auto-merge: $(calls)"

# Without required status checks (e.g. only required reviews), the PR could
# merge on approval with CI still running.
auto_merge RULE_CHECKS=0 CLASSIC_CHECKS=0 || fail "no required checks must not fail the sync"
! armed || fail "a branch without required status checks must not be armed: $(calls)"
noticed || fail "a branch without required status checks must log a notice: $(cat "${tmp_dir}/log")"

for error in "GraphQL: Pull request Branch does not have required protected branch rules (enablePullRequestAutoMerge)" \
    "GraphQL: Pull request Protected branch rules not configured for this branch (enablePullRequestAutoMerge)" \
    "GraphQL: Pull request Auto merge is not allowed for this repository (enablePullRequestAutoMerge)"; do
    auto_merge GH_API_ERROR="${error}" || fail "'${error}' must not fail the sync"
    noticed || fail "'${error}' must log a notice: $(cat "${tmp_dir}/log")"
done
auto_merge GH_API_ERROR="HTTP 502: Bad Gateway" || fail "an unexpected error must not fail the sync"
grep -Fq '::warning title=Config sync PR not auto-merged::' "${tmp_dir}/log" ||
    fail "an unexpected error must warn: $(cat "${tmp_dir}/log")"

# Turning the input off disarms a PR that an earlier run armed.
auto_merge AUTO_MERGE=false || fail "auto-merge: false must not fail the sync"
grep -q 'disablePullRequestAutoMerge' <(calls) || fail "auto-merge: false must disarm the PR: $(calls)"
! armed || fail "auto-merge: false must not arm the PR: $(calls)"
auto_merge AUTO_MERGE=false GH_API_ERROR="not enabled" || fail "a PR that was never armed must not fail the sync"

auto_merge PR_NUMBER= || fail "no PR must not fail the sync"
[ ! -s "${tmp_dir}/calls" ] || fail "no PR must not call gh: $(calls)"

echo "✓ config-sync: enable-auto-merge.sh arms squash auto-merge only where status checks are required, and never fails the sync."

# sync-files.sh doesn't bootstrap the ruff.toml template when the repository
# configures ruff elsewhere: ruff.toml would take precedence and replace it.
sync_script="${repo_root}/scripts/config-sync/sync-files.sh"
consumer="${tmp_dir}/consumer"

# Runs the sync with sync-templates in a fresh consumer checkout; $1 is a
# file to create there, $2 its content.
sync_templates() {
    rm -rf "${consumer}"
    mkdir -p "${consumer}/.config-sync-source/config-sync"
    cp -R "${repo_root}/config-sync/templates" "${consumer}/.config-sync-source/config-sync/templates"
    git -C "${consumer}/.config-sync-source" init --quiet
    git -C "${consumer}/.config-sync-source" -c user.name=t -c user.email=t@t \
        -c commit.gpgsign=false commit --quiet --allow-empty -m init
    [ -z "$1" ] || printf '%s\n' "$2" >"${consumer}/$1"
    (
        cd "${consumer}"
        GITHUB_REPOSITORY=DevSecNinja/example GITHUB_OUTPUT="${tmp_dir}/output" SYNC_TEMPLATES=true \
            IGNORE_FILE=.github/.config-sync-ignore SOURCE_DIR=.config-sync-source/config-sync \
            bash "${sync_script}" >"${tmp_dir}/log" 2>&1
    ) || fail "sync step failed: $(cat "${tmp_dir}/log")"
}

sync_templates "" ""
cmp -s "${repo_root}/config-sync/templates/ruff.toml" "${consumer}/ruff.toml" ||
    fail "a repository without ruff config must get the ruff.toml template"
sync_templates pyproject.toml $'[project]\nname = "x"\n\n[tool.ruffle]\nx = 1'
[ -e "${consumer}/ruff.toml" ] || fail "[tool.ruffle] in pyproject.toml is not ruff config"
for config in "[tool.ruff]" "[tool.ruff.lint]" "  [tool.ruff.format]"; do
    sync_templates pyproject.toml $'[project]\nname = "x"\n\n'"${config}"$'\nline-length = 100'
    [ ! -e "${consumer}/ruff.toml" ] || fail "ruff.toml must not be added next to ${config} in pyproject.toml"
    grep -Fq "ruff.toml skipped: configured in [tool.ruff] in pyproject.toml" "${tmp_dir}/log" ||
        fail "the skipped ruff.toml must be logged: $(cat "${tmp_dir}/log")"
done
sync_templates .ruff.toml "line-length = 100"
[ ! -e "${consumer}/ruff.toml" ] || fail "ruff.toml must not be added next to .ruff.toml"

[ -e "${consumer}/biome.json" ] || fail "a repository without Biome config must get the biome.json template"
sync_templates biome.jsonc "{}"
[ ! -e "${consumer}/biome.json" ] || fail "biome.json must not be added next to biome.jsonc"
grep -Fq "biome.json skipped: configured in biome.jsonc" "${tmp_dir}/log" ||
    fail "the skipped biome.json must be logged: $(cat "${tmp_dir}/log")"

echo "✓ config-sync: sync-files.sh keeps the ruff.toml and biome.json templates out of repositories that configure them elsewhere."

# sync-files.sh bootstraps .gitattributes even without sync-templates, never
# overwrites it, and warns when an existing one has no LF default.
gitattributes_template="${repo_root}/config-sync/templates/.gitattributes"

# Runs the sync without sync-templates in a fresh consumer checkout. $1 is the
# content of its .gitattributes (empty: no file, @symlink: a dangling symlink,
# otherwise printed with %b), $2 of its .config-sync-ignore.
sync_bootstrap() {
    rm -rf "${consumer}" "${tmp_dir}/output"
    mkdir -p "${consumer}/.config-sync-source/config-sync" "${consumer}/.github"
    cp -R "${repo_root}/config-sync/templates" "${consumer}/.config-sync-source/config-sync/templates"
    git -C "${consumer}/.config-sync-source" init --quiet
    git -C "${consumer}/.config-sync-source" -c user.name=t -c user.email=t@t \
        -c commit.gpgsign=false commit --quiet --allow-empty -m init
    # Already present, so .gitattributes is the only file that can change.
    printf '{ extends: ["github>DevSecNinja/.github//.renovate/default.json5"] }\n' >"${consumer}/renovate.json5"
    printf 'extends = [".lefthook/shared.toml"]\n' >"${consumer}/.lefthook.toml"
    if [ "$1" = "@symlink" ]; then
        # Where the file system allows symlinks: a dangling one.
        ln -s missing/target "${consumer}/.gitattributes" 2>/dev/null || true
    elif [ -n "$1" ]; then
        printf '%b' "$1" >"${consumer}/.gitattributes"
    fi
    [ -z "$2" ] || printf '%s\n' "$2" >"${consumer}/.github/.config-sync-ignore"
    (
        cd "${consumer}"
        GITHUB_REPOSITORY=DevSecNinja/example GITHUB_OUTPUT="${tmp_dir}/output" SYNC_TEMPLATES=false \
            IGNORE_FILE=.github/.config-sync-ignore SOURCE_DIR=.config-sync-source/config-sync \
            bash "${sync_script}" >"${tmp_dir}/log" 2>&1
    ) || fail "sync step failed: $(cat "${tmp_dir}/log")"
}

lf_warned() { grep -Fq '::warning file=.gitattributes,' "${tmp_dir}/log"; }

sync_bootstrap "" ""
cmp -s "${gitattributes_template}" "${consumer}/.gitattributes" ||
    fail "a repository without .gitattributes must get the template, even without sync-templates"
grep -Fxq updated=1 "${tmp_dir}/output" || fail "bootstrapping .gitattributes must open a sync PR"
! lf_warned || fail "the .gitattributes template must not trigger the LF warning: $(cat "${tmp_dir}/log")"
[ ! -e "${consumer}/.mise.toml" ] || fail "other templates still require sync-templates"

own='* text=auto eol=lf\n*.ics -text\n'
sync_bootstrap "${own}" ""
[ "$(cat "${consumer}/.gitattributes")" = "$(printf '%b' "${own}")" ] || fail "an existing .gitattributes must never be overwritten"
grep -Fxq updated=0 "${tmp_dir}/output" || fail "an existing .gitattributes must not open a sync PR"
! lf_warned || fail "a .gitattributes with an LF default must not warn"

lf_cases=(
    '* text=auto eol=lf\r\n*.ps1 text eol=crlf\r\n'
    '# Defaults\n*   text=auto   eol=lf\n*.bat text eol=crlf\n'
    '* text=auto eol=crlf\n* eol=lf\n'
    '* text=auto eol=lf\n* !eol\n* eol=lf\n'
    '"*" text=auto eol=lf\n'
)
no_lf_cases=(
    '* text=auto\n*.ps1 text eol=crlf\n'
    '* text=auto eol=crlf\n*.yml text eol=lf\n'
    '* text=auto eol=lf\n* eol=crlf\n'
    '* text=auto eol=lf\n* !eol\n'
    '* text=auto eol=lf\n* -eol\n'
    '# * text=auto eol=lf\n*.sh text eol=lf\n'
)
for attributes in "${lf_cases[@]}"; do
    sync_bootstrap "${attributes}" ""
    ! lf_warned || fail "LF as the last * eol must not warn: ${attributes}"
done
for attributes in "${no_lf_cases[@]}"; do
    sync_bootstrap "${attributes}" ""
    lf_warned || fail "a .gitattributes without an LF default must warn: ${attributes}"
done

sync_bootstrap "" ".gitattributes"
[ ! -e "${consumer}/.gitattributes" ] || fail "an ignored .gitattributes must not be bootstrapped"
sync_bootstrap '* text=auto eol=crlf\n' ".gitattributes"
! lf_warned || fail "an ignored .gitattributes must not warn"

# A .gitattributes symlink is the repository's, even when it dangles.
sync_bootstrap "@symlink" ""
if [ -L "${consumer}/.gitattributes" ]; then
    [ ! -e "${consumer}/missing" ] ||
        fail "a dangling .gitattributes symlink must not be written through: $(cat "${tmp_dir}/log")"
    grep -Fxq updated=0 "${tmp_dir}/output" || fail "a .gitattributes symlink must not open a sync PR"
fi

echo "✓ config-sync: sync-files.sh bootstraps .gitattributes without overwriting it and warns when it has no LF default."

# sync-files.sh bootstraps .lefthook.toml even without sync-templates, unless
# the repository has a lefthook config under another name, and warns when an
# existing config doesn't load the shared hooks.
lefthook_template="${repo_root}/config-sync/templates/.lefthook.toml"

# Runs the sync without sync-templates in a fresh consumer checkout. $1 is a
# lefthook config to create ("" for none, or "<path>=<content>"), $2 the
# content of its .config-sync-ignore, $3 an optional second config.
sync_lefthook() {
    rm -rf "${consumer}" "${tmp_dir}/output"
    mkdir -p "${consumer}/.config-sync-source/config-sync" "${consumer}/.github" "${consumer}/.config"
    cp -R "${repo_root}/config-sync/templates" "${consumer}/.config-sync-source/config-sync/templates"
    git -C "${consumer}/.config-sync-source" init --quiet
    git -C "${consumer}/.config-sync-source" -c user.name=t -c user.email=t@t \
        -c commit.gpgsign=false commit --quiet --allow-empty -m init
    # Already present, so the lefthook config is the only file that can change.
    printf '{ extends: ["github>DevSecNinja/.github//.renovate/default.json5"] }\n' >"${consumer}/renovate.json5"
    printf '* text=auto eol=lf\n' >"${consumer}/.gitattributes"
    local config
    for config in "$1" "${3:-}"; do
        [ -n "${config}" ] || continue
        mkdir -p "$(dirname "${consumer}/${config%%=*}")"
        printf '%b' "${config#*=}" >"${consumer}/${config%%=*}"
    done
    [ -z "$2" ] || printf '%s\n' "$2" >"${consumer}/.github/.config-sync-ignore"
    (
        cd "${consumer}"
        GITHUB_REPOSITORY=DevSecNinja/example GITHUB_OUTPUT="${tmp_dir}/output" SYNC_TEMPLATES=false \
            IGNORE_FILE=.github/.config-sync-ignore SOURCE_DIR=.config-sync-source/config-sync \
            bash "${sync_script}" >"${tmp_dir}/log" 2>&1
    ) || fail "sync step failed: $(cat "${tmp_dir}/log")"
}
shared_warned() { grep -Fq "does not load the shared hooks::" "${tmp_dir}/log"; }
# Checked and found loading the shared hooks: no warning and no parse notice.
shared_loaded() { ! shared_warned && ! grep -Fq " not checked::" "${tmp_dir}/log"; }

sync_lefthook "" ""
cmp -s "${lefthook_template}" "${consumer}/.lefthook.toml" ||
    fail "a repository without a lefthook config must get the .lefthook.toml template, even without sync-templates"
grep -Fxq updated=1 "${tmp_dir}/output" || fail "bootstrapping .lefthook.toml must open a sync PR"
shared_loaded || fail "the .lefthook.toml template must load the shared hooks: $(cat "${tmp_dir}/log")"

own='extends = [".lefthook/shared.toml"]\n\n[pre-commit.commands.bats]\nrun = "bats tests"\n'
sync_lefthook ".lefthook.toml=${own}" ""
[ "$(cat "${consumer}/.lefthook.toml")" = "$(printf '%b' "${own}")" ] || fail "an existing .lefthook.toml must never be overwritten"
grep -Fxq updated=0 "${tmp_dir}/output" || fail "an existing .lefthook.toml must not open a sync PR"
shared_loaded || fail "a .lefthook.toml that loads the shared hooks must not warn"

for config in lefthook.yml .lefthook.yaml lefthook.json .lefthook.jsonc lefthook.toml .config/lefthook.yml .config/lefthook.toml; do
    sync_lefthook "${config}=extends:\n  - .lefthook/shared.toml\n" ""
    [ ! -e "${consumer}/.lefthook.toml" ] || fail ".lefthook.toml must not be added next to ${config}"
    grep -Fq ".lefthook.toml skipped: configured in ${config}" "${tmp_dir}/log" ||
        fail "the skipped .lefthook.toml must be logged for ${config}: $(cat "${tmp_dir}/log")"
done

sync_lefthook "lefthook.yml=pre-commit:\n  commands:\n    lint:\n      run: make lint\n" ""
grep -Fq "::warning file=lefthook.yml,title=lefthook.yml does not load the shared hooks::" "${tmp_dir}/log" ||
    fail "a lefthook config without the shared hooks must warn: $(cat "${tmp_dir}/log")"
# The template with its extends line commented out: only the header comment
# still names the shared file.
sync_lefthook ".lefthook.toml=$(sed 's/^extends = /# extends = /' "${lefthook_template}")\n" ""
grep -Fq "::warning file=.lefthook.toml,title=.lefthook.toml does not load the shared hooks::" "${tmp_dir}/log" ||
    fail "a commented-out extends entry must warn: $(cat "${tmp_dir}/log")"
sync_lefthook '.lefthook.jsonc={\n  // extends: [".lefthook/shared.toml"]\n  "pre-commit": {}\n}\n' ""
shared_warned || fail "a // comment must not count as loading the shared hooks: $(cat "${tmp_dir}/log")"
sync_lefthook '.lefthook.jsonc={\n  /* "extends": [\n    ".lefthook/shared.toml"\n  ], */\n  "pre-commit": {}\n}\n' ""
shared_warned || fail "a /* */ comment must not count as loading the shared hooks: $(cat "${tmp_dir}/log")"
# Comment markers inside JSON strings (globs, URLs) are not comments.
sync_lefthook '.lefthook.json={"pre-commit": {"commands": {"a": {"run": "a", "exclude": ["vendor/**"]}}},\n "extends": [".lefthook/shared.toml"],\n "pre-push": {"commands": {"b": {"run": "b", "glob": ["**/*.sh"]}}}}\n' ""
shared_loaded || fail "globs around an active extends entry must not hide it: $(cat "${tmp_dir}/log")"
sync_lefthook '.lefthook.jsonc={\n  // https://lefthook.dev\n  "extends": ["./.lefthook/shared.toml",],\n  "pre-commit": {"commands": {"a": {"run": "echo http://x /* y */"}}},\n}\n' ""
shared_loaded || fail "a JSONC config with strings, trailing commas and ./ must load the shared hooks: $(cat "${tmp_dir}/log")"
sync_lefthook "lefthook.yml=extends: [\".lefthook/shared.toml\"]\n" ""
shared_loaded || fail "a YAML flow-list extends must load the shared hooks: $(cat "${tmp_dir}/log")"
# lefthook resolves the path and expands globs (filepath.Glob: * doesn't cross /).
for entry in '.lefthook/*.toml' '.lefthook/../.lefthook/shared.toml' './.lefthook/shared.toml' '.lefthook/shared.tom?'; do
    sync_lefthook ".lefthook.toml=extends = [\"${entry}\"]\n" ""
    shared_loaded || fail "extends entry ${entry} loads the shared hooks: $(cat "${tmp_dir}/log")"
done
for entry in '*.toml' '.lefthook/other.toml' '*/shared.toml/x' '.lefthook/shared.toml '; do
    sync_lefthook ".lefthook.toml=extends = [\"${entry}\"]\n" ""
    shared_warned || fail "extends entry ${entry} doesn't load the shared hooks: $(cat "${tmp_dir}/log")"
done
# lefthook follows extends in extended files too; a cycle ends the search.
sync_lefthook '.lefthook.toml=extends = [".lefthook/repo.json"]\n' "" '.lefthook/repo.json={"extends": [".lefthook/shared.toml"]}\n'
shared_loaded || fail "a config that extends the shared hooks through another file loads them: $(cat "${tmp_dir}/log")"
sync_lefthook '.lefthook.toml=extends = [".lefthook/*.json"]\n' "" '.lefthook/repo.json={"extends": [".lefthook.toml"]}\n'
shared_warned || fail "an extends cycle without the shared file must warn: $(cat "${tmp_dir}/log")"
# A local-only lefthook config is a lefthook config too.
sync_lefthook "lefthook-local.yml=extends:\n  - .lefthook/shared.toml\n" ""
[ ! -e "${consumer}/.lefthook.toml" ] || fail ".lefthook.toml must not be added next to lefthook-local.yml"
shared_loaded || fail "a local-only config that loads the shared hooks must not warn: $(cat "${tmp_dir}/log")"
sync_lefthook "lefthook.toml=extends = [\"unterminated\n" ""
grep -Fq "::notice file=lefthook.toml,title=lefthook.toml not checked::" "${tmp_dir}/log" ||
    fail "a config that can't be parsed must get a notice: $(cat "${tmp_dir}/log")"
! shared_warned || fail "a config that can't be parsed must not warn"
# lefthook reads lefthook.yml before .lefthook.yml before lefthook.toml
# (extension first), so the check follows the file lefthook loads.
sync_lefthook "lefthook.toml=extends = [\".lefthook/shared.toml\"]\n" "" \
    ".lefthook.yml=pre-commit:\n  commands:\n    lint:\n      run: make lint\n"
grep -Fq "::warning file=.lefthook.yml,title=" "${tmp_dir}/log" ||
    fail "the check must follow lefthook's search order (.lefthook.yml before lefthook.toml): $(cat "${tmp_dir}/log")"
sync_lefthook "lefthook.yml=pre-commit:\n  commands:\n    lint:\n      run: make lint\n" "lefthook.yml"
! shared_warned || fail "an ignored lefthook config must not warn"
sync_lefthook "" ".lefthook.toml"
[ ! -e "${consumer}/.lefthook.toml" ] || fail "an ignored .lefthook.toml must not be bootstrapped"

echo "✓ config-sync: sync-files.sh bootstraps .lefthook.toml next to no other lefthook config and warns when a config skips the shared hooks."
