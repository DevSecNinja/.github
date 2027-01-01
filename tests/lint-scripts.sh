#!/usr/bin/env bash
#
# Tests the linter scripts in scripts/lint/ that .github/workflows/lint.yml runs
# in both lint modes (#537). gitleaks has its own test, lint-gitleaks-report.sh.
#
# Each script runs in a scratch repository. Stand-ins for mise and curl record
# how they were called, so the tests pin down which config, files and flags
# each linter gets without installing the linters.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scripts="${repo_root}/scripts/lint"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v jq >/dev/null 2>&1 || fail "jq is not installed"
# The real pwsh, before the stand-ins below shadow it.
real_pwsh="$(command -v pwsh || true)"

# `mise which <tool>` succeeds for the tools in $FAKE_TOOLS. `mise exec -- <cmd>`
# records the working directory and command in $MISE_LOG, creates $FAKE_WRITES (empty)
# and $FAKE_SARIF (an empty SARIF report, or $FAKE_SARIF_BODY) when set, and exits $FAKE_EXIT.
mkdir -p "${tmp_dir}/bin"
cat >"${tmp_dir}/bin/mise" <<'EOF'
#!/usr/bin/env bash
case "$1" in
which) [[ " ${FAKE_TOOLS} " == *" $2 "* ]] ;;
exec)
    shift 2
    # REAL_EXEC runs the real tool, for tests of the tool's own behaviour.
    [ -z "${REAL_EXEC:-}" ] || exec "$@"
    printf '%s: %s\n' "${PWD}" "$*" >>"${MISE_LOG}"
    [ -z "${FAKE_STDOUT:-}" ] || echo "${FAKE_STDOUT}"
    [ -z "${FAKE_WRITES:-}" ] || touch "${FAKE_WRITES}"
    sarif_body='{"version": "2.1.0", "runs": []}'
    [ -z "${FAKE_SARIF_BODY:-}" ] || sarif_body="${FAKE_SARIF_BODY}"
    [ -z "${FAKE_SARIF:-}" ] || echo "${sarif_body}" >"${FAKE_SARIF}"
    exit "${FAKE_EXIT:-0}"
    ;;
*) exit 2 ;;
esac
EOF
# `curl -sf <url>` serves the central config-sync/files from $FAKE_CENTRAL: the
# contents API lists the file names, raw URLs return a file.
cat >"${tmp_dir}/bin/curl" <<'EOF'
#!/usr/bin/env bash
url="${*: -1}"
case "${url}" in
https://api.github.com/repos/DevSecNinja/.github/contents/config-sync/files)
    find "${FAKE_CENTRAL}" -type f | while IFS= read -r file; do
        printf '  {\n    "name": "%s",\n' "${file##*/}"
    done
    ;;
https://raw.githubusercontent.com/DevSecNinja/.github/main/config-sync/files/*)
    cat "${FAKE_CENTRAL}/${url##*/}"
    ;;
*) exit 22 ;;
esac
EOF
chmod +x "${tmp_dir}/bin/mise" "${tmp_dir}/bin/curl"

export PATH="${tmp_dir}/bin:${PATH}"
export MISE_LOG="${tmp_dir}/mise.log"
export GITHUB_OUTPUT="${tmp_dir}/output"
export GITHUB_STEP_SUMMARY="${tmp_dir}/summary.md"
export RUNNER_TEMP="${tmp_dir}/runner-temp"
export FAKE_TOOLS="dprint yamlfmt yamllint shellcheck shfmt trivy checkov"
export FAKE_CENTRAL="${tmp_dir}/central"
export CONFIG_DIR="" EXCLUDE_PATTERN="" UPLOAD_SARIF=true FAKE_EXIT=0

repo="${tmp_dir}/repo"
config="${tmp_dir}/config"
mkdir -p "${repo}/sub" "${repo}/vendor" "${config}" "${FAKE_CENTRAL}"
touch "${repo}/mise.toml" "${repo}/a.yml" "${repo}/sub/b.yaml" "${repo}/a.sh" "${repo}/sub/b.sh" "${repo}/vendor/v.sh"
touch "${config}/dprint.json" "${config}/.yamlfmt.yaml" "${config}/.yamllint.yaml" "${config}/.shellcheckrc" "${config}/trivy.yaml"

# Runs scripts/lint/$2.sh in directory $1 with the extra environment in $3...
# $2 may add arguments: "require-mise-tool dprint". Sets status, out (stdout
# and stderr), log (mise calls), outputs and summary.
run_in() {
    local dir="$1" script args
    read -r script args <<<"$2"
    shift 2
    rm -rf "${RUNNER_TEMP}"
    mkdir -p "${RUNNER_TEMP}"
    : >"${MISE_LOG}"
    : >"${GITHUB_OUTPUT}"
    : >"${GITHUB_STEP_SUMMARY}"
    status=0
    # shellcheck disable=SC2086 # split the arguments
    out="$(cd "${dir}" && env "$@" bash "${scripts}/${script}.sh" ${args} 2>&1)" || status=$?
    out="${out//$'\r'/}" # jq on Windows ends lines with CRLF
    log="$(cat "${MISE_LOG}")"
    outputs="$(cat "${GITHUB_OUTPUT}")"
    summary="$(cat "${GITHUB_STEP_SUMMARY}")"
}
run() { run_in "${repo}" "$@"; }

expect_status() {
    [ "${status}" -eq "$1" ] || fail "$2: expected exit $1, got ${status}: ${out}"
}
# xargs exits 123 when the linter it runs fails.
expect_failure() {
    [ "${status}" -ne 0 ] || fail "$1: expected a failure: ${out}"
}
expect_out() {
    grep -Fq -- "$1" <<<"${out}" || fail "$2: expected '$1' in the output: ${out}"
}
expect_log() {
    grep -Fq -- "$1" <<<"${log}" || fail "$2: expected the mise call '$1': ${log}"
}

# require-mise-tool: a mise config is required, and the tool must be pinned.
mkdir -p "${tmp_dir}/bare/.config/mise"
run_in "${tmp_dir}/bare" "require-mise-tool dprint"
expect_status 1 "no mise config"
expect_out "::error::No mise config found." "no mise config"
touch "${tmp_dir}/bare/.config/mise/config.toml"
run_in "${tmp_dir}/bare" "require-mise-tool dprint"
expect_status 0 ".config/mise/config.toml counts as a mise config"
run "require-mise-tool dprint" FAKE_TOOLS=yamlfmt
expect_status 1 "an unpinned tool"
expect_out "::error::'dprint' is not pinned in this repository's mise config." "an unpinned tool"
[ -z "${log}" ] || fail "an unpinned tool must not run: ${log}"

# Every linter that needs a pinned tool checks for it first.
for script in dprint yamlfmt yamllint shellcheck shfmt trivy checkov; do
    run "${script}" FAKE_TOOLS=""
    expect_status 1 "${script} without its tool"
    expect_out "::error::'${script}' is not pinned" "${script} without its tool"
    [ -z "${log}" ] || fail "${script} must not run without its tool: ${log}"
done

# dprint, yamlfmt and yamllint use the lint-config-dir config when it has one.
run dprint
expect_status 0 dprint
expect_log "${repo}: dprint check --allow-no-files" dprint
run dprint CONFIG_DIR="${config}"
expect_log "dprint check --config ${config}/dprint.json --config-discovery=false --allow-no-files" "dprint with a config dir"
run yamlfmt
expect_log "yamlfmt -lint" yamlfmt
expect_log "a.yml" yamlfmt
expect_log "sub/b.yaml" yamlfmt
run yamlfmt CONFIG_DIR="${config}"
expect_log "yamlfmt -conf ${config}/.yamlfmt.yaml -lint" "yamlfmt with a config dir"
run yamllint CONFIG_DIR="${config}"
expect_log "yamllint -c ${config}/.yamllint.yaml" "yamllint with a config dir"
run yamllint FAKE_EXIT=1
expect_failure "a failing yamllint"
# lint-yamlfmt-exclude and lint-yamllint-exclude take one path glob per line;
# lint-dprint-exclude adds dprint globs to the config's excludes.
run yamlfmt EXCLUDE_PATTERN="sub/*"
expect_log "${repo}: yamlfmt -lint ./a.yml" "yamlfmt with an exclude"
grep -Fq sub/ <<<"${log}" && fail "yamlfmt must skip the excluded paths: ${log}"
run yamllint CONFIG_DIR="${config}" EXCLUDE_PATTERN=$'a.yml\n  sub/*  \n'
expect_status 0 "yamllint with every file excluded"
[ -z "${log}" ] || fail "yamllint must not run when every file is excluded: ${log}"
run dprint EXCLUDE_PATTERN=$'automations.yaml\nblueprints/**'
expect_log "${repo}: dprint check --allow-no-files --excludes automations.yaml blueprints/**" "dprint with excludes"
run dprint CONFIG_DIR="${config}" EXCLUDE_PATTERN="vendor"
expect_log "--config-discovery=false --allow-no-files --excludes vendor" "dprint with a config dir and an exclude"

# The shellcheck script checks every *.sh except the excluded paths, with the
# config dir's .shellcheckrc unless the repository has its own.
run shellcheck GITHUB_WORKSPACE="${repo}" EXCLUDE_PATTERN="vendor/*"
expect_status 0 shellcheck
expect_log "${repo}: shellcheck" shellcheck
expect_log "${repo}/a.sh" shellcheck
expect_log "${repo}/sub/b.sh" shellcheck
grep -Fq vendor <<<"${log}" && fail "shellcheck must skip the excluded paths: ${log}"
run shellcheck GITHUB_WORKSPACE="${repo}" CONFIG_DIR="${config}"
expect_log "${repo}: shellcheck --rcfile ${config}/.shellcheckrc" "shellcheck with a config dir"
expect_log "${repo}/vendor/v.sh" "shellcheck without an exclude"
touch "${repo}/.shellcheckrc"
run shellcheck GITHUB_WORKSPACE="${repo}" CONFIG_DIR="${config}"
expect_out "::notice::.shellcheckrc already exists; using the local file" "shellcheck with a local .shellcheckrc"
expect_log "${repo}: shellcheck ${repo}/" "shellcheck with a local .shellcheckrc"
grep -Fq -- --rcfile <<<"${log}" && fail "shellcheck must use the local .shellcheckrc: ${log}"
rm "${repo}/.shellcheckrc"
run shellcheck GITHUB_WORKSPACE="${repo}" FAKE_EXIT=1
expect_failure "a failing shellcheck"

# The real shellcheck applies the config dir's .shellcheckrc: it used to be
# copied to the working directory, where shellcheck never looks for it.
command -v shellcheck >/dev/null 2>&1 || fail "shellcheck is not installed; run 'mise install'"
rc_repo="${tmp_dir}/rc-repo"
mkdir -p "${rc_repo}/scripts" "${tmp_dir}/rc-config"
touch "${rc_repo}/mise.toml"
# shellcheck disable=SC2016 # the fixture's $foo is literal
printf '#!/usr/bin/env bash\nfoo=1\necho "$foo"\n' >"${rc_repo}/scripts/braces.sh"
echo "enable=require-variable-braces" >"${tmp_dir}/rc-config/.shellcheckrc"
# An empty home: a developer's ~/.shellcheckrc (or XDG one) mustn't apply.
mkdir -p "${tmp_dir}/rc-home/.config"
rc_env=(HOME="${tmp_dir}/rc-home" XDG_CONFIG_HOME="${tmp_dir}/rc-home/.config" REAL_EXEC=1 GITHUB_WORKSPACE="${rc_repo}")
run_in "${rc_repo}" shellcheck "${rc_env[@]}"
expect_status 0 "real shellcheck without a config dir"
run_in "${rc_repo}" shellcheck "${rc_env[@]}" CONFIG_DIR="${tmp_dir}/rc-config"
expect_failure "real shellcheck with the config dir's .shellcheckrc"
expect_out "SC2250" "real shellcheck with the config dir's .shellcheckrc"

# shfmt diffs every *.sh except the excluded paths.
run shfmt EXCLUDE_PATTERN="vendor/*"
expect_status 0 shfmt
expect_log "shfmt --diff" shfmt
expect_log "./sub/b.sh" shfmt
grep -Fq vendor <<<"${log}" && fail "shfmt must skip the excluded paths: ${log}"
run shfmt FAKE_EXIT=1
expect_failure "a failing shfmt"

# checkov, trivy and zizmor write SARIF for code scanning (checkov and trivy
# findings then don't fail the step), or gate on their exit code without it.
# A checkov or trivy run that writes no valid SARIF crashed and fails.
run checkov FAKE_EXIT=1 FAKE_SARIF="${RUNNER_TEMP}/results_sarif.sarif"
expect_status 0 "checkov with SARIF"
expect_log "checkov -d . --output sarif --output-file-path ${RUNNER_TEMP}" "checkov with SARIF"
run checkov FAKE_EXIT=2
expect_status 1 "checkov writing no SARIF"
expect_out "::error::checkov wrote no valid SARIF report, so it didn't scan" "checkov writing no SARIF"
run checkov FAKE_EXIT=1 FAKE_WRITES="${RUNNER_TEMP}/results_sarif.sarif"
expect_status 1 "checkov writing an empty SARIF file"
run checkov FAKE_EXIT=1 FAKE_SARIF="${RUNNER_TEMP}/results_sarif.sarif" FAKE_SARIF_BODY='{"runs": []}'
expect_status 1 "checkov writing SARIF without a version"
run checkov UPLOAD_SARIF=false FAKE_EXIT=1
expect_status 1 "checkov without SARIF"
expect_log "checkov -d . --compact --quiet" "checkov without SARIF"
run trivy CONFIG_DIR="${config}" FAKE_EXIT=1 FAKE_SARIF="${RUNNER_TEMP}/trivy.sarif"
expect_status 0 "trivy with SARIF"
expect_log "trivy fs --config ${config}/trivy.yaml --scanners misconfig,secret --format sarif --output ${RUNNER_TEMP}/trivy.sarif ." "trivy with SARIF"
run trivy FAKE_EXIT=2
expect_status 1 "trivy writing no SARIF"
expect_out "::error::trivy wrote no valid SARIF report, so it didn't scan" "trivy writing no SARIF"
run trivy UPLOAD_SARIF=false FAKE_EXIT=1
expect_status 1 "trivy without SARIF"
expect_log "trivy fs --scanners misconfig,secret --exit-code 1 ." "trivy without SARIF"
# A repository's .trivyignore.yaml (reviewed, expiring exceptions) is passed
# with --ignorefile; trivy only reads that file when told to.
ignore_repo="${tmp_dir}/trivy-ignore"
mkdir -p "${ignore_repo}"
touch "${ignore_repo}/mise.toml" "${ignore_repo}/.trivyignore.yaml"
run_in "${ignore_repo}" trivy FAKE_SARIF="${RUNNER_TEMP}/trivy.sarif"
expect_status 0 "trivy with a .trivyignore.yaml"
expect_log "trivy fs --ignorefile .trivyignore.yaml --scanners misconfig,secret --format sarif" "trivy with a .trivyignore.yaml"
run_in "${ignore_repo}" trivy CONFIG_DIR="${config}" UPLOAD_SARIF=false
expect_log "trivy fs --config ${config}/trivy.yaml --ignorefile .trivyignore.yaml --scanners misconfig,secret --exit-code 1 ." "trivy with a .trivyignore.yaml and a config dir"
run trivy FAKE_SARIF="${RUNNER_TEMP}/trivy.sarif"
grep -Fq -- --ignorefile <<<"${log}" && fail "trivy must not pass --ignorefile without a .trivyignore.yaml: ${log}"
run zizmor
expect_status 0 "zizmor with SARIF"
expect_log "zizmor --persona pedantic --config ${scripts}/zizmor.yml --format sarif ." "zizmor with SARIF"
[ -f "${RUNNER_TEMP}/zizmor.sarif" ] || fail "zizmor must write ${RUNNER_TEMP}/zizmor.sarif"
run zizmor UPLOAD_SARIF=false FAKE_EXIT=1
expect_status 1 "zizmor without SARIF"
expect_log "${repo}: zizmor --persona pedantic --config ${scripts}/zizmor.yml ." "zizmor without SARIF"
# The gate (lint-zizmor-blocking) fails on high-severity, high-confidence
# findings only, and never writes SARIF.
rm -f "${RUNNER_TEMP}/zizmor.sarif"
run zizmor ZIZMOR_GATE=true FAKE_EXIT=1
expect_status 1 "zizmor gate"
expect_log "${repo}: zizmor --persona pedantic --config ${scripts}/zizmor.yml --min-severity high --min-confidence high ." "zizmor gate"
[ ! -f "${RUNNER_TEMP}/zizmor.sarif" ] || fail "the zizmor gate must not write SARIF"
# A repo's own zizmor config replaces the shared one (zizmor loads one config).
for own in .github/zizmor.yml zizmor.yaml; do
    own_repo="${tmp_dir}/zizmor-own-${own//[\/.]/-}"
    mkdir -p "${own_repo}/.github"
    touch "${own_repo}/${own}"
    run_in "${own_repo}" zizmor UPLOAD_SARIF=false
    expect_status 0 "zizmor with its own ${own}"
    expect_log "${own_repo}: zizmor --persona pedantic ." "zizmor with its own ${own}"
done
# A repo config may ignore whole files, never lines (file.yml:LINE or
# file.yml:LINE:COLUMN): those go stale when the workflow changes. zizmor still
# runs and writes SARIF; the step then fails. Comments don't count.
zizmor_ignores="${tmp_dir}/zizmor-ignores"
mkdir -p "${zizmor_ignores}/.github"
printf -- '---\nrules:\n  template-injection:\n    ignore:\n      # was deploy.yml:12\n      - deploy.yml\n' \
    >"${zizmor_ignores}/.github/zizmor.yml"
run_in "${zizmor_ignores}" zizmor
expect_status 0 "a file-level zizmor ignore"
printf -- '---\nrules:\n  ref-version-mismatch:\n    ignore:\n      - lint.yml:21\n      - deploy.yml\n  unpinned-uses:\n    ignore: ["test.yml:26:7"]\n' \
    >"${zizmor_ignores}/.github/zizmor.yml"
run_in "${zizmor_ignores}" zizmor
expect_status 1 "zizmor line ignores"
expect_out "::error file=.github/zizmor.yml,line=5,title=zizmor line ignore::rules.ref-version-mismatch.ignore lists 'lint.yml:21'" \
    "a line ignore"
expect_out "::error file=.github/zizmor.yml,line=8,title=zizmor line ignore::rules.unpinned-uses.ignore lists 'test.yml:26:7'" \
    "a line:column ignore"
expect_out "inline '# zizmor: ignore[unpinned-uses]' comment" "the inline alternative"
expect_out "ignore the whole file ('test.yml')" "the file-level alternative"
! grep -Fq "lists 'deploy.yml'" <<<"${out}" || fail "a file-level ignore must be allowed: ${out}"
expect_out "2 line-number ignore(s) in .github/zizmor.yml." "zizmor line ignores"
expect_log "${zizmor_ignores}: zizmor --persona pedantic --format sarif ." "zizmor line ignores"
[ -f "${RUNNER_TEMP}/zizmor.sarif" ] || fail "zizmor must still write SARIF with line ignores"

# The language linters see the tracked files of their language, minus every
# path the shared dprint.json excludes (vendored and generated files).
code="${tmp_dir}/code"
mkdir -p "${code}/sub"
git -C "${code}" init -q
touch "${code}/mise.toml" "${code}/a.py" "${code}/sub/b.pyi" "${code}/untracked.py" "${code}/c.sh"
excluded=()
while IFS= read -r pattern; do
    pattern="${pattern%$'\r'}" # jq on Windows ends lines with CRLF
    # **/node_modules -> sub/node_modules/x.py, .venv*/** -> .venvx/x.py
    path="${pattern/#\*\*\//sub/}"
    path="${path%/\*\*}"
    path="${path//\*/x}/x.py"
    mkdir -p "${code}/${path%/*}"
    touch "${code}/${path}"
    excluded+=("${path}")
done < <(jq -r '.excludes[] | select(endswith(".md") | not)' "${repo_root}/config-sync/files/dprint.json")
[ "${#excluded[@]}" -ge 10 ] || fail "expected the dprint.json excludes, got: ${excluded[*]}"
git -C "${code}" add -f -- mise.toml a.py sub/b.pyi c.sh "${excluded[@]}"
listed="$(cd "${code}" && bash "${scripts}/language-files.sh" python | tr '\0' '\n')"
[ "${listed}" = $'a.py\nsub/b.pyi' ] || fail "language-files.sh python must list only a.py and sub/b.pyi; got: ${listed}"
run_in "${code}" "language-files bogus"
expect_status 2 "an unknown language"

run_in "${code}" "detect-language python"
expect_status 0 "a repository with Python files"
[ "${outputs}" = found=true ] || fail "expected found=true; got: ${outputs}"
run "detect-language python"
expect_status 0 "a repository without Python files"
[ "${outputs}" = found=false ] || fail "expected found=false; got: ${outputs}"
expect_out "::notice::No python files found; skipping its linter" "a repository without Python files"

# A repository with Python files that doesn't pin ruff opts out: ruff is
# skipped with a warning that names the fix, and the step passes (#567).
run_in "${code}" ruff
expect_status 0 "ruff without its pin"
expect_out "::warning title=ruff is not pinned::" "ruff without its pin"
expect_out "pin ruff in .mise.toml" "ruff without its pin"
expect_out "ruff.toml" "ruff without its pin"
[ -z "${log}" ] || fail "ruff must not run without its pin: ${log}"
[ -z "${outputs}" ] || fail "ruff without its pin must not report a SARIF report: ${outputs}"

# ruff lints and format-checks only those files, and writes SARIF for code
# scanning without letting it gate the step.
export FAKE_TOOLS="${FAKE_TOOLS} ruff"
run_in "${code}" ruff
expect_status 0 "ruff with SARIF"
expect_log "ruff check --force-exclude --no-fix --exit-zero --output-format sarif --output-file ${RUNNER_TEMP}/ruff.sarif -- a.py sub/b.pyi" \
    "ruff with SARIF"
expect_log "ruff check --force-exclude --no-fix --output-format github -- a.py sub/b.pyi" "ruff with SARIF"
expect_log "ruff format --force-exclude --diff -- a.py sub/b.pyi" "ruff with SARIF"
[ "${outputs}" = sarif=true ] || fail "ruff must report its SARIF report; got: ${outputs}"
run_in "${code}" ruff UPLOAD_SARIF=false FAKE_EXIT=1
expect_status 1 "a failing ruff"
grep -Fq sarif <<<"${log}${outputs}" && fail "ruff without SARIF must not write it: ${log} ${outputs}"
expect_log "ruff format --force-exclude --diff" "a failing ruff check must not skip the format check"
git -C "${code}" rm -q --cached a.py sub/b.pyi
run_in "${code}" ruff
expect_status 0 "ruff without Python files"
expect_out "::notice::No Python files found; skipping ruff" "ruff without Python files"
[ -z "${log}" ] || fail "ruff must not run without Python files: ${log}"
run_in "${code}" ruff FAKE_TOOLS=""
expect_out "::notice::No Python files found; skipping ruff" "a repository without Python files must not warn about the pin"
grep -Fq '::warning' <<<"${out}" && fail "a repository without Python files must not warn about the ruff pin: ${out}"

# Biome checks the JavaScript, TypeScript, JSON and CSS files in one read-only
# `biome ci` run, which also writes SARIF when asked.
mkdir -p "${code}/.specify"
touch "${code}/a.json" "${code}/b.mjs" "${code}/sub/c.tsx" "${code}/sub/d.css" "${code}/e.md" "${code}/.specify/f.json"
git -C "${code}" add -f -- a.json b.mjs sub/c.tsx sub/d.css e.md .specify/f.json
listed="$(cd "${code}" && bash "${scripts}/language-files.sh" web | tr '\0' '\n')"
[ "${listed}" = $'a.json\nb.mjs\nsub/c.tsx\nsub/d.css' ] ||
    fail "language-files.sh web must list the JavaScript, TypeScript, JSON and CSS files; got: ${listed}"
# Biome steps aside for ESLint, unless lint-biome-with-eslint clears STEP_ASIDE_FOR.
touch "${code}/sub/.eslintrc"
git -C "${code}" add -f -- sub/.eslintrc
run_in "${code}" "detect-language web" STEP_ASIDE_FOR=eslint
[ "${outputs}" = found=false ] || fail "Biome must step aside for ESLint; got: ${outputs}"
expect_out "::notice::The repository has eslint config; skipping the web linter" "a repository with ESLint"
run_in "${code}" "detect-language web" STEP_ASIDE_FOR=
[ "${outputs}" = found=true ] || fail "lint-biome-with-eslint must run Biome; got: ${outputs}"
git -C "${code}" rm -q --cached sub/.eslintrc
run_in "${code}" "detect-language web" STEP_ASIDE_FOR=eslint
[ "${outputs}" = found=true ] || fail "Biome must run without ESLint; got: ${outputs}"
# Without a biome pin, Biome warns how to opt in and skips instead of failing.
run_in "${code}" biome FAKE_TOOLS=""
expect_status 0 "Biome without its tool"
expect_out "::warning title=biome is not pinned::" "Biome without its tool"
expect_out "pin biome in .mise.toml" "Biome without its tool"
expect_out "biome.json" "Biome without its tool"
[ -z "${log}${outputs}" ] || fail "Biome without its tool must not run: ${log} ${outputs}"
# Excluding every file skips Biome before it needs a pin.
run_in "${code}" biome FAKE_TOOLS="" EXCLUDE_PATTERN="*"
expect_status 0 "Biome with every file excluded"
expect_out "::notice::No JavaScript, TypeScript, JSON or CSS files found; skipping Biome" "Biome with every file excluded"
grep -Fq '::warning' <<<"${out}" && fail "a repository without Biome's files must not warn about the biome pin: ${out}"
export FAKE_TOOLS="${FAKE_TOOLS} biome"
biome_call="biome ci --no-errors-on-unmatched --reporter=default --reporter=github"
run_in "${code}" biome FAKE_WRITES="${RUNNER_TEMP}/biome.sarif"
expect_status 0 "Biome with SARIF"
expect_log "${biome_call} --reporter=sarif --reporter-file=${RUNNER_TEMP}/biome.sarif -- a.json b.mjs sub/c.tsx sub/d.css" \
    "Biome with SARIF"
[ "${outputs}" = sarif=true ] || fail "Biome must report its SARIF report; got: ${outputs}"
run_in "${code}" biome FAKE_EXIT=1
expect_status 1 "a failing Biome"
[ -z "${outputs}" ] || fail "Biome must not report a SARIF report it didn't write: ${outputs}"
# Biome before 2.4.0 lacks multiple reporters: it warns and skips.
run_in "${code}" biome FAKE_STDOUT="Version: 2.3.11"
expect_status 0 "Biome 2.3.11"
expect_out "::warning title=biome is too old::This repository pins biome 2.3.11" "Biome 2.3.11"
[[ "${log}" != *"biome ci"* ]] || fail "Biome 2.3.11 must not run: ${log}"
run_in "${code}" biome FAKE_STDOUT="Version: 2.4.0"
expect_log "biome ci" "Biome 2.4.0"
run_in "${code}" biome UPLOAD_SARIF=false
expect_status 0 "Biome without SARIF"
expect_log "${biome_call} -- a.json" "Biome without SARIF"
run_in "${code}" biome UPLOAD_SARIF=false EXCLUDE_PATTERN="sub/*"
[[ "${log}" == *"${biome_call} -- a.json b.mjs" ]] || fail "lint-biome-exclude must skip sub/: ${log}"
git -C "${code}" rm -q --cached a.json b.mjs sub/c.tsx sub/d.css
run_in "${code}" biome
expect_status 0 "Biome without its files"
expect_out "::notice::No JavaScript, TypeScript, JSON or CSS files found; skipping Biome" "Biome without its files"
[ -z "${log}" ] || fail "Biome must not run without its files: ${log}"

# PSScriptAnalyzer runs psscriptanalyzer.ps1 with pwsh, which is not a mise
# tool. The stand-in pwsh logs its arguments and the files of -PathList.
cat >"${tmp_dir}/bin/pwsh" <<'EOF'
#!/usr/bin/env bash
printf 'pwsh %s\n' "${*##*/scripts/lint/}" >>"${MISE_LOG}"
while [ "$#" -gt 0 ]; do
    [ "$1" != -PathList ] || printf 'files: %s\n' "$(tr '\0' ' ' <"$2")" >>"${MISE_LOG}"
    shift
done
[ -z "${FAKE_WRITES:-}" ] || touch "${FAKE_WRITES}"
exit "${FAKE_EXIT:-0}"
EOF
chmod +x "${tmp_dir}/bin/pwsh"
touch "${code}/a.ps1" "${code}/sub/b.psm1" "${code}/sub/c.psd1" "${code}/.specify/d.ps1"
git -C "${code}" add -f -- a.ps1 sub/b.psm1 sub/c.psd1 .specify/d.ps1
run_in "${code}" psscriptanalyzer
expect_status 0 "PowerShell files without psscriptanalyzer-version"
expect_out "::warning title=psscriptanalyzer-version is not set::This repository has PowerShell files, but PSScriptAnalyzer is skipped" \
    "PowerShell files without psscriptanalyzer-version"
expect_out "To lint them, pass psscriptanalyzer-version" "the skip warning must name the fix"
[ -z "${log}" ] || fail "PSScriptAnalyzer must not run without a version: ${log}"
[ -z "${outputs}" ] || fail "a skipped PSScriptAnalyzer must not report a SARIF report: ${outputs}"
export PSSCRIPTANALYZER_VERSION=1.25.0
pssa_call="pwsh -NoProfile -NonInteractive -File psscriptanalyzer.ps1 -Version 1.25.0"
pssa_call+=" -PathList ${RUNNER_TEMP}/psscriptanalyzer-files"
run_in "${code}" psscriptanalyzer FAKE_WRITES="${RUNNER_TEMP}/psscriptanalyzer.sarif"
expect_status 0 "PSScriptAnalyzer with SARIF"
expect_log "${pssa_call} -SarifFile ${RUNNER_TEMP}/psscriptanalyzer.sarif" "PSScriptAnalyzer with SARIF"
expect_log "files: a.ps1 sub/b.psm1 sub/c.psd1 " "PSScriptAnalyzer must get the PowerShell files, minus the excludes"
[ "${outputs}" = sarif=true ] || fail "PSScriptAnalyzer must report its SARIF report; got: ${outputs}"
run_in "${code}" psscriptanalyzer FAKE_EXIT=1 UPLOAD_SARIF=false
expect_status 1 "a failing PSScriptAnalyzer"
[[ "${log}" == "${pssa_call}"$'\n'* ]] || fail "PSScriptAnalyzer without SARIF: ${log}"
[ -z "${outputs}" ] || fail "PSScriptAnalyzer must not report a SARIF report it didn't write: ${outputs}"
git -C "${code}" rm -q --cached a.ps1 sub/b.psm1 sub/c.psd1
run_in "${code}" psscriptanalyzer PSSCRIPTANALYZER_VERSION=
expect_status 0 "PSScriptAnalyzer without PowerShell files"
expect_out "::notice::No PowerShell files found; skipping PSScriptAnalyzer" "PSScriptAnalyzer without PowerShell files"
[ -z "${log}" ] || fail "PSScriptAnalyzer must not run without PowerShell files: ${log}"

# The real psscriptanalyzer.ps1, when pwsh and PSScriptAnalyzer are installed
# (ubuntu-24.04 runners ship both): it analyzes file names with wildcard
# characters literally, and the template's settings keep parse errors.
pssa_version=""
if [ -n "${real_pwsh}" ]; then
    pssa_version="$("${real_pwsh}" -NoProfile -Command \
        '(Get-Module -ListAvailable PSScriptAnalyzer | Sort-Object Version | Select-Object -Last 1).Version.ToString()' |
        tr -d '\r')" || true
fi
if [ -z "${pssa_version}" ]; then
    echo "::notice::pwsh or PSScriptAnalyzer is not installed; skipping the psscriptanalyzer.ps1 run"
else
    ps_dir="${tmp_dir}/powershell"
    mkdir -p "${ps_dir}"
    printf 'gci\n' >"${ps_dir}/deploy[1].ps1"
    printf 'Get-ChildItem\n' >"${ps_dir}/deploy1.ps1"
    printf 'function Get-X {\n' >"${ps_dir}/broken.ps1"
    cp "${repo_root}/config-sync/templates/PSScriptAnalyzerSettings.psd1" "${ps_dir}/"
    ps1="${scripts}/psscriptanalyzer.ps1"
    if command -v cygpath >/dev/null 2>&1; then ps1="$(cygpath -w "${ps1}")"; fi
    # Analyzes the files $@ of ${ps_dir}; sets status and out.
    run_pssa() {
        printf '%s\0' "$@" >"${ps_dir}/files"
        status=0
        out="$(cd "${ps_dir}" &&
            "${real_pwsh}" -NoProfile -NonInteractive -File "${ps1}" -Version "${pssa_version}" -PathList files 2>&1)" ||
            status=$?
        out="${out//$'\r'/}"
    }
    run_pssa 'deploy[1].ps1' deploy1.ps1
    expect_status 1 "PSScriptAnalyzer on deploy[1].ps1"
    expect_out "::warning file=deploy[1].ps1,line=1,col=1,title=PSAvoidUsingCmdletAliases::" \
        "deploy[1].ps1 must be analyzed, not deploy1.ps1 twice"
    run_pssa deploy1.ps1
    expect_status 0 "PSScriptAnalyzer on a clean file"
    run_pssa broken.ps1
    expect_status 1 "a script that doesn't parse, with the template settings"
    expect_out "::error file=broken.ps1," "a script that doesn't parse, with the template settings"
fi

# The SARIF filter drops checkov's skipped checks (level none, or an accepted
# suppression from an inline checkov:skip comment, with or without a status)
# and tolerates a missing report. Suppressions under review or rejected stay.
run checkov-sarif-filter
expect_status 0 "the SARIF filter without a report"
mkdir -p "${RUNNER_TEMP}"
sarif='{"runs": [{"results": [
  {"ruleId": "skipped", "level": "none"},
  {"ruleId": "found", "level": "error"},
  {"ruleId": "accepted", "level": "warning", "suppressions": [{"kind": "inSource", "status": "accepted"}]},
  {"ruleId": "no-status", "level": "warning", "suppressions": [{"kind": "inSource"}]},
  {"ruleId": "github-state", "level": "warning", "suppressions": [{"state": "accepted"}]},
  {"ruleId": "found", "level": "warning", "suppressions": []},
  {"ruleId": "found", "level": "warning", "suppressions": [{"kind": "external", "status": "underReview"}]},
  {"ruleId": "found", "level": "warning", "suppressions": [{"kind": "external", "status": "rejected"}]}
]}]}'
(cd "${repo}" && printf '%s\n' "${sarif}" >"${RUNNER_TEMP}/results_sarif.sarif" && bash "${scripts}/checkov-sarif-filter.sh") ||
    fail "the SARIF filter failed"
[ "$(jq -c '[.runs[].results[].ruleId]' "${RUNNER_TEMP}/results_sarif.sarif")" = '["found","found","found","found"]' ] ||
    fail "the SARIF filter must keep only reported checks: $(cat "${RUNNER_TEMP}/results_sarif.sarif")"

# Go linting runs only when the Go version file exists, and then needs a
# golangci-lint version.
run go-version-file GO_VERSION_FILE=go.mod
expect_status 0 "a repository without go.mod"
[ "${outputs}" = exists=false ] || fail "expected exists=false; got: ${outputs}"
expect_out "::notice::go.mod not found; skipping Go linter" "a repository without go.mod"
touch "${repo}/go.mod"
run go-version-file GO_VERSION_FILE=go.mod
[ "${outputs}" = exists=true ] || fail "expected exists=true; got: ${outputs}"
rm "${repo}/go.mod"
run golangci-lint-version GO_VERSION_FILE=go.mod
expect_status 1 "a Go repository without golangci-lint-version"
expect_out "::error::Go linting is required (go.mod found) but no golangci-lint-version input was provided." \
    "a Go repository without golangci-lint-version"

# The single-job mode accepts auto and single only (parallel never reaches it).
for mode in auto single; do
    run lint-job-mode LINT_JOB_MODE="${mode}"
    expect_status 0 "lint-job-mode ${mode}"
done
run lint-job-mode LINT_JOB_MODE=bogus
expect_status 1 "an unknown lint-job-mode"
expect_out "::error::lint-job-mode must be one of: auto, single, parallel (got 'bogus')." "an unknown lint-job-mode"

# The single-job report lists every step and fails on any failure.
passed='{"dprint":{"outcome":"success"},"go":{"outcome":"skipped"}}'
run report-results STEP_RESULTS="${passed}" JOB_STATUS=success
expect_status 0 "passing linters"
expect_out "All enabled linters passed." "passing linters"
# shellcheck disable=SC2016 # literal backticks
grep -Fqx '| `go` | skipped |' <<<"${summary}" || fail "the summary must list every step; got: ${summary}"
failed='{"dprint":{"outcome":"failure"},"shfmt":{"outcome":"success"},"trivy":{"outcome":"failure"}}'
run report-results STEP_RESULTS="${failed}" JOB_STATUS=success
expect_status 1 "failing linters"
expect_out "::error::Lint step 'dprint' failed; see its log above." "failing linters"
expect_out "::error::Lint step 'trivy' failed; see its log above." "failing linters"
grep -Fq "'shfmt'" <<<"${out}" && fail "a passing step must not be reported as failed: ${out}"
# With lint-fail-on-error off, only the blocking steps (the secret scan) fail.
run report-results STEP_RESULTS="${failed}" JOB_STATUS=success BLOCKING_STEPS="gitleaks gitleaks-sarif"
expect_status 0 "non-blocking failing linters"
expect_out "::warning::Lint step 'dprint' failed; see its log above. It doesn't fail the job" "non-blocking failing linters"
grep -Fq '::error::' <<<"${out}" && fail "non-blocking failures must be warnings: ${out}"
gitleaks_failed='{"gitleaks":{"outcome":"failure"},"trivy":{"outcome":"failure"}}'
run report-results STEP_RESULTS="${gitleaks_failed}" JOB_STATUS=success BLOCKING_STEPS="gitleaks gitleaks-sarif"
expect_status 1 "a failing gitleaks step"
expect_out "::error::Lint step 'gitleaks' failed; see its log above." "a failing gitleaks step"
expect_out "::warning::Lint step 'trivy' failed" "a failing gitleaks step"
run report-results STEP_RESULTS="${passed}" JOB_STATUS=failure BLOCKING_STEPS="gitleaks gitleaks-sarif"
expect_status 1 "a failed setup step with blocking steps"
run report-results STEP_RESULTS="${passed}" JOB_STATUS=failure
expect_status 1 "a failed setup step"
expect_out "::error::A setup step failed before the linters could run" "a failed setup step"

# Config drift compares every central config file that exists locally.
echo "same" >"${FAKE_CENTRAL}/.editorconfig"
echo "central" >"${FAKE_CENTRAL}/.yamllint.yaml"
echo "missing" >"${FAKE_CENTRAL}/dprint.json"
echo "same" >"${repo}/.editorconfig"
echo "central" >"${repo}/.yamllint.yaml"
run config-drift
expect_status 0 "config without drift"
expect_out "✓ .editorconfig matches" "config without drift"
expect_out "::warning::dprint.json exists in central repo but not locally (skipping)" "config without drift"
expect_out "All config files match the central repository." "config without drift"
echo "local" >"${repo}/.yamllint.yaml"
run config-drift
expect_status 1 "drifted config"
expect_out "::error::.yamllint.yaml has drifted from central config" "drifted config"
expect_out "+central" "drifted config"

# line-endings fails on text files committed with CRLF or mixed line endings.
# -text and binary paths are stored byte for byte and skipped; eol=crlf paths
# pass, because git stores them with LF.
eol="${tmp_dir}/eol"
mkdir -p "${eol}/sub"
git -C "${eol}" init -q
printf 'a\nb\n' >"${eol}/lf.txt"
printf 'a\r\nb\r\n' >"${eol}/feed.ics"
printf 'a\r\n' >"${eol}/asset.dat"
printf 'a\0\r\n' >"${eol}/blob"
printf 'a\r\n' >"${eol}/run.bat"
printf '* text=auto eol=lf\n*.ics -text\n*.dat binary\n*.bat text eol=crlf\n' >"${eol}/.gitattributes"
git -C "${eol}" -c core.autocrlf=false add -A
run_in "${eol}" line-endings
expect_status 0 "LF, -text, binary and eol=crlf files"
expect_out "✓ No text file is committed with CRLF line endings (6 files checked)." "LF, -text, binary and eol=crlf files"

# Files committed with CRLF before the .gitattributes rule, staged as is.
stage_raw() {
    local sha
    printf '%b' "$2" >"${eol}/$1"
    sha="$(git -C "${eol}" hash-object -w --no-filters -- "$1")"
    git -C "${eol}" update-index --add --cacheinfo "100644,${sha},$1"
}
stage_raw sub/crlf.txt 'a\r\nb\r\n'
stage_raw mixed.md 'a\nb\r\n'
stage_raw 'odd,name%.txt' 'a\r\n'
# An eol=crlf path still stored with CRLF (committed before its rule) is reported too.
stage_raw legacy.bat 'a\r\n'
# A path with leading and trailing tabs (index only: not every file system allows them).
tab_sha="$(printf 'a\r\n' | git -C "${eol}" hash-object -w --no-filters --stdin)"
git -C "${eol}" -c core.protectNTFS=false update-index --add --cacheinfo "100644,${tab_sha},"$'\ttabs.txt\t'
run_in "${eol}" line-endings
expect_status 1 "CRLF files"
expect_out "::error file=sub/crlf.txt,title=CRLF line endings::sub/crlf.txt is committed with CRLF line endings." "CRLF files"
expect_out "::error file=mixed.md,title=CRLF line endings::" "mixed line endings"
expect_out "::error file=odd%2Cname%25.txt,title=CRLF line endings::odd,name%25.txt is committed" "an escaped path"
expect_out "::error file="$'\ttabs.txt\t'",title=CRLF line endings::" "a path with tabs"
expect_out "::error file=legacy.bat,title=CRLF line endings::" "an eol=crlf path stored with CRLF"
expect_out "5 text file(s) are committed with CRLF line endings" "CRLF files"
expect_out 'run "git add .gitattributes" and "git add --renormalize ."' "the fix"
! grep -Fq "feed.ics" <<<"${out}" || fail "a -text path must not be reported: ${out}"
run_in "${eol}" line-endings LINT_LINE_ENDINGS_BLOCKING=false
expect_status 0 "CRLF files without blocking"
expect_out "::warning file=sub/crlf.txt,title=CRLF line endings::" "CRLF files without blocking"
run_in "${eol}" line-endings LINT_LINE_ENDINGS_BLOCKING=bogus
expect_status 2 "an invalid blocking value"
# A failing scan fails the linter instead of reporting no CRLF.
mkdir -p "${tmp_dir}/not-a-repo"
run_in "${tmp_dir}/not-a-repo" line-endings GIT_CEILING_DIRECTORIES="${tmp_dir}"
expect_failure "outside a git repository"
! grep -Fq "No text file is committed" <<<"${out}" || fail "a failed scan must not report success: ${out}"

# attestations verifies each ghcr.io/<owner>/ image pinned in a tracked dev
# container or Compose file once, by digest when one is pinned, from the
# registry bundle. A stand-in gh records its calls and fails for the
# references in $FAKE_UNATTESTED.
cat >"${tmp_dir}/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GH_LOG}"
[[ " ${FAKE_PRIVATE:-} " != *" ${3#oci://} "* ]] || { echo "GET https://ghcr.io/token: UNAUTHORIZED: authentication required"; exit 1; }
[[ " ${FAKE_UNATTESTED:-} " != *" ${3#oci://} "* ]] || { echo "no attestations found"; exit 1; }
EOF
chmod +x "${tmp_dir}/bin/gh"
export GH_LOG="${tmp_dir}/gh.log"
digest="sha256:$(printf '%064d' 7)"
att="${tmp_dir}/att"
mkdir -p "${att}/.devcontainer" "${att}/services/app"
git -C "${att}" init -q
printf '{ "image": "ghcr.io/devsecninja/dev-image:v1.2.3" }\n' >"${att}/.devcontainer/devcontainer.json"
printf 'services:\n  app:\n    image: ghcr.io/devsecninja/apps/app:abc123@%s\n  db:\n    image: ghcr.io/other/db:1\n' \
    "${digest}" >"${att}/services/app/compose.yaml"
printf 'services:\n  again:\n    image: ghcr.io/devsecninja/dev-image:v1.2.3\n' >"${att}/docker-compose.yml"
printf 'image: ghcr.io/devsecninja/untracked:1\n' >"${att}/compose.override.yaml"
git -C "${att}" add .devcontainer services docker-compose.yml
attest() {
    : >"${GH_LOG}"
    run_in "${att}" attestations GITHUB_REPOSITORY_OWNER=DevSecNinja "$@"
    gh_calls="$(cat "${GH_LOG}")"
}
attest
expect_status 0 "attested images"
expect_out "✓ ghcr.io/devsecninja/dev-image:v1.2.3 is attested by a DevSecNinja workflow." "attested images"
grep -Fxq "attestation verify oci://ghcr.io/devsecninja/apps/app@${digest} --owner DevSecNinja --bundle-from-oci" \
    <<<"${gh_calls}" || fail "a pinned digest must be verified without its tag: ${gh_calls}"
[ "$(wc -l <<<"${gh_calls}")" -eq 2 ] || fail "each reference must be verified once, tracked files only: ${gh_calls}"
! grep -Fq "ghcr.io/other/" <<<"${gh_calls}" || fail "third-party images must be skipped: ${gh_calls}"
# Only active image values count; a variable tag keeps its literal digest, and
# a variable digest can't be verified, so it is reported, never truncated.
# shellcheck disable=SC2016 # literal Compose variables
printf '# image: ghcr.io/devsecninja/retired:v1\nservices:\n  var:\n    image: ghcr.io/devsecninja/var:${TAG:-v1}@%s\n  open:\n    image: "ghcr.io/devsecninja/open:v1@${DIGEST}" # pinned at deploy\n' \
    "${digest}" >"${att}/compose.extra.yaml"
printf '{\n  // "image": "ghcr.io/devsecninja/old-dev:1",\n  "name": "x"\n}\n' >"${att}/.devcontainer.json"
# Any JSON(C) or YAML layout counts: a value on the line after its key with a
# trailing comma, flow mappings, anchors merged into a service, Compose's
# !reset and !override tags, and a tab in a tracked path.
mkdir -p "${att}/layouts/a" "${att}/layouts/b" "${att}/broken" "${att}/tab"$'\t'"dir"
printf '{\n  "name": "dev", /* block */\n  "image":\n    "ghcr.io/devsecninja/next-line:v1",\n}\n' \
    >"${att}/layouts/a/devcontainer.json"
printf 'x-base: &base\n  image: ghcr.io/devsecninja/anchored:v1\nservices: {flow: {image: ghcr.io/devsecninja/flow:1}, merged: {<<: *base}}\n' \
    >"${att}/layouts/b/compose.yaml"
printf 'services:\n  tagged:\n    image: !override ghcr.io/devsecninja/override:v1\n    ports: !reset []\n  bad:\n    image: "ghcr.io/devsecninja/bad\\n::error::injected"\n' \
    >"${att}/layouts/b/compose.override.yml"
printf 'services:\n  tabbed:\n    image: ghcr.io/devsecninja/tabbed:v1\n' >"${att}/tab"$'\t'"dir/compose.yaml"
printf 'services: [\n' >"${att}/broken/compose.yaml"
mkdir -p "${att}/layouts/c"
printf 'services:\n  nul:\n    image: "ghcr.io/devsecninja/nul:v1\\0ignored"\n' >"${att}/layouts/c/compose.yaml"
git -C "${att}" add compose.extra.yaml .devcontainer.json layouts broken "tab"$'\t'"dir"
attest FAKE_PRIVATE="ghcr.io/devsecninja/flow:1"
expect_status 0 "variables and comments without blocking"
grep -Fxq "attestation verify oci://ghcr.io/devsecninja/var@${digest} --owner DevSecNinja --bundle-from-oci" \
    <<<"${gh_calls}" || fail "a variable tag must keep the literal digest: ${gh_calls}"
! grep -Eq "retired|old-dev|open" <<<"${gh_calls}" || fail "comments and unresolved values must not be verified: ${gh_calls}"
for image in next-line:v1 flow:1 anchored:v1 override:v1 tabbed:v1; do
    grep -Fq "oci://ghcr.io/devsecninja/${image} " <<<"${gh_calls}" || fail "${image} must be found in any layout: ${gh_calls}"
done
# shellcheck disable=SC2016 # literal Compose variable
expect_out '::warning file=compose.extra.yaml,title=Unresolved image::ghcr.io/devsecninja/open:v1@${DIGEST} uses a variable' \
    "an unresolved digest"
expect_out "::warning file=broken/compose.yaml,title=Unreadable file::broken/compose.yaml can't be parsed" "a broken file"
expect_out "::warning file=layouts/c/compose.yaml,title=Unreadable file::layouts/c/compose.yaml can't be parsed (image value contains a NUL character)" \
    "a NUL in an image value"
! grep -Fq "devsecninja/nul" <<<"${gh_calls}" || fail "a value with a NUL must not be verified: ${gh_calls}"
expect_out "::warning file=layouts/b/compose.yaml,title=Unreadable image::ghcr.io/devsecninja/flow:1 can't be read" \
    "a registry read failure is not a missing attestation"
expect_out "title=Invalid image::ghcr.io/devsecninja/bad%0A::error::injected is not a valid image reference." \
    "a value with a newline"
! grep -q '^::error::injected' <<<"${out}" || fail "an image value must not inject a workflow command: ${out}"
! grep -Fq "devsecninja/bad" <<<"${gh_calls}" || fail "an invalid value must not be verified: ${gh_calls}"
git -C "${att}" rm -q -r --cached compose.extra.yaml .devcontainer.json layouts broken "tab"$'\t'"dir"
attest FAKE_UNATTESTED="ghcr.io/devsecninja/apps/app@${digest}"
expect_status 0 "an unattested image without blocking"
expect_out "::warning file=services/app/compose.yaml,title=Unattested image::ghcr.io/devsecninja/apps/app@${digest} has no" \
    "an unattested image without blocking"
expect_out "no attestations found" "the gh output"
expect_out "1 of 2 pinned ghcr.io/devsecninja/ image(s) or file(s) failed" "the summary"
attest FAKE_UNATTESTED="ghcr.io/devsecninja/apps/app@${digest}" LINT_ATTESTATIONS_BLOCKING=true
expect_status 1 "an unattested image with blocking"
expect_out "::error file=services/app/compose.yaml,title=Unattested image::" "an unattested image with blocking"
attest LINT_ATTESTATIONS_BLOCKING=bogus
expect_status 2 "an invalid blocking value"
run_in "${eol}" attestations GITHUB_REPOSITORY_OWNER=DevSecNinja
expect_status 0 "no pinned images"
expect_out "✓ No ghcr.io/devsecninja/ image is pinned" "no pinned images"

# action-pins fails on a commit-SHA `uses:` pin whose comment Renovate can't
# read a version or branch from, in tracked workflows, actions and workflow
# templates.
pins="${tmp_dir}/pins"
sha="$(printf '%040d' 1)"
mkdir -p "${pins}/.github/workflows" "${pins}/actions/setup" "${pins}/workflow-templates" "${pins}/docs"
git -C "${pins}" init -q
cat >"${pins}/.github/workflows/ok.yml" <<EOF
jobs:
  call:
    uses: DevSecNinja/.github/.github/workflows/pages.yml@${sha} # v6.4.0
  build:
    steps:
      - uses: actions/checkout@${sha} # v4
      - uses: "github/codeql-action/init@${sha}" # codeql-bundle-v2.20.0
      - uses: owner/repo@${sha} # tag=v1.2.3
      - uses: owner/repo@${sha}  # renovate: pin v1.2.3 reviewed
      - uses: hacs/action@${sha} # main
      - uses: owner/tab-space@${sha}	 # v1.2.3
      - uses: actions/setup-node@v4
      - uses: ./local-action
      - uses: docker://alpine@sha256:$(printf '%064d' 2)
      # - uses: owner/commented@${sha}
      - run: |
          cat <<END
          uses: owner/heredoc@${sha}
          END
      - uses: owner/with-input@v1
        with:
          uses: owner/input@${sha}
        env:
          uses: owner/env@${sha}
EOF
run_pins() {
    status=0
    out="$(cd "${pins}" && python3 "${scripts}/action-pins.py" 2>&1)" || status=$?
}
git -C "${pins}" add .github
run_pins
expect_status 0 "tracked pins"
expect_out "✓ Every commit-SHA action pin has a version comment Renovate can track (1 files checked)." "tracked pins"
cat >"${pins}/.github/workflows/bad.yaml" <<EOF
jobs:
  call:
    uses: DevSecNinja/.github/.github/workflows/pages.yml@${sha} # reviewed blueprint
  build:
    steps:
      - uses: owner/bare@${sha}
      - uses: home-assistant/actions/hassfest@${sha} # master 2026-10-12
      - uses: owner/excluded@${sha} # ratchet:exclude
      - uses: owner/tabbed@${sha}	# v1.2.3
      - { uses: owner/flow@${sha} }
      - "uses": owner/quoted-key@${sha} # v1.2.3
      - uses:
          owner/next-line@${sha} # v1.2.3
EOF
printf 'runs:\n  steps:\n    - uses: owner/in-action@%s\n' "${sha}" >"${pins}/actions/setup/action.yml"
printf 'jobs:\n  a:\n    uses: owner/template/.github/workflows/x.yml@%s\n' "${sha}" >"${pins}/workflow-templates/t.yml"
printf 'steps:\n  - uses: owner/elsewhere@%s\n' "${sha}" >"${pins}/docs/example.yml"
printf 'steps:\n  - uses: owner/untracked@%s\n' "${sha}" >"${pins}/.github/workflows/untracked.yml"
git -C "${pins}" add .github/workflows/bad.yaml actions workflow-templates docs
run_pins
expect_status 1 "untracked pins"
expect_out "::error file=.github/workflows/bad.yaml,line=3,title=Untracked action pin::DevSecNinja/.github/.github/workflows/pages.yml@${sha} is pinned" \
    "a comment without a version"
expect_out "::error file=.github/workflows/bad.yaml,line=6,title=Untracked action pin::owner/bare@${sha}" "a pin without a comment"
expect_out "::error file=.github/workflows/bad.yaml,line=7,title=Untracked action pin::home-assistant/actions/hassfest@${sha}" \
    "a branch name followed by more words"
expect_out "::error file=.github/workflows/bad.yaml,line=8,title=Untracked action pin::owner/excluded@${sha}" "ratchet:exclude"
expect_out "::error file=.github/workflows/bad.yaml,line=9,title=Untracked action pin::owner/tabbed@${sha} is pinned" \
    "a tab-separated comment, which Renovate misses"
expect_out "::error file=actions/setup/action.yml,line=3,title=Untracked action pin::owner/in-action@${sha}" "a composite action"
expect_out "::error file=workflow-templates/t.yml,line=3,title=Untracked action pin::owner/template/" "a workflow template"
for layout in 10:owner/flow 11:owner/quoted-key 13:owner/next-line; do
    expect_out "::error file=.github/workflows/bad.yaml,line=${layout%%:*},title=Untracked action pin::${layout#*:}@${sha} is pinned to a commit SHA in a layout Renovate doesn't read" \
        "a layout Renovate doesn't read: ${layout#*:}"
done
expect_out "10 \`uses:\` line(s) pin a commit SHA without a version comment" "untracked pins"
! grep -Eq "owner/(elsewhere|untracked|heredoc|input|env)" <<<"${out}" || fail "only uses values in tracked workflows, actions and templates are checked: ${out}"
# A failing file listing fails the check instead of passing.
status=0
out="$(cd "${tmp_dir}/not-a-repo" && GIT_CEILING_DIRECTORIES="${tmp_dir}" python3 "${scripts}/action-pins.py" 2>&1)" || status=$?
expect_status 2 "action-pins outside a git repository"
expect_out "::error title=Action pin check::Can't list the tracked files:" "action-pins outside a git repository"
# A tracked file it can't read fails the check instead of counting as checked.
git -C "${pins}" rm -q -r --cached .github/workflows/bad.yaml actions workflow-templates
rm "${pins}/.github/workflows/ok.yml"
run_pins
expect_status 2 "an unreadable tracked file"
expect_out "::error file=.github/workflows/ok.yml,title=Action pin check::Can't read .github/workflows/ok.yml" "an unreadable tracked file"

echo "lint scripts: OK"
