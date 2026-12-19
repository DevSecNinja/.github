#!/usr/bin/env bash
#
# Tests the gitleaks steps of .github/workflows/lint.yml (#501, #520).
#
# "Run gitleaks" scans only a pull request's own commits on PRs, and the full
# history on other events, reporting only. "Report gitleaks findings" turns PR
# findings (and full-history findings of private repositories) into one
# annotation per finding plus a step-summary table. Full-history findings of
# public repositories go only to a SARIF file for code scanning: the public
# log shows a count.
#
# Both steps run scripts in scripts/lint/, here against scratch repositories
# holding obviously fake GitHub tokens. The tokens are generated at test time
# so no committed fixture trips the repository's own secret scan.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workflow="${repo_root}/.github/workflows/lint.yml"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v gitleaks >/dev/null 2>&1 || fail "gitleaks is not installed; run 'mise install'"
command -v jq >/dev/null 2>&1 || fail "jq is not installed"

# Both lint modes run the same two scripts; the contract test keeps their
# `run:` lines identical.
run_script="${repo_root}/scripts/lint/gitleaks.sh"
report_script="${repo_root}/scripts/lint/gitleaks-report.sh"
grep -Fq -- '--redact' "${run_script}" || fail "'Run gitleaks' must keep --redact"
for step in "Run gitleaks|gitleaks" "Report gitleaks findings|gitleaks-report"; do
    # shellcheck disable=SC2016 # literal workflow text
    calls="$(grep -A15 -Fx "      - name: ${step%|*}" "${workflow}" |
        grep -Fxc "        run: bash \"\${RUNNER_TEMP}/devsecninja-lint/scripts/lint/${step#*|}.sh\"" || true)"
    [ "${calls}" -eq 2 ] || fail "both lint modes must run scripts/lint/${step#*|}.sh in '${step%|*}' (found ${calls})"
done

# Stand-ins for mise (`mise which`, `mise exec --`) and for the visibility
# lookup `gh api repos/<repo> --jq .visibility`, answered from $FAKE_VISIBILITY.
mkdir -p "${tmp_dir}/bin"
cat >"${tmp_dir}/bin/mise" <<'EOF'
#!/usr/bin/env bash
case "$1" in
which) command -v "$2" ;;
exec) shift 2 && exec "$@" ;;
*) exit 2 ;;
esac
EOF
cat >"${tmp_dir}/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = api ] && [[ " $* " == *" .visibility "* ]] && [ "${FAKE_VISIBILITY}" != error ] || exit 1
echo "${FAKE_VISIBILITY}"
EOF
chmod +x "${tmp_dir}/bin/mise" "${tmp_dir}/bin/gh"

chars="$(head -c 4096 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9')"
[ "${#chars}" -ge 108 ] || fail "could not generate random fixture data"
old_token="ghp_${chars:0:36}"
new_token="ghp_${chars:36:36}"
odd_token="ghp_${chars:72:36}"

# Creates repository $1 with an "old" commit holding old.txt and a "new" commit
# holding "fake,token.txt", each with a fake token unless $2 is "clean".
make_repo() {
    local repo="${tmp_dir}/$1"
    mkdir -p "${repo}"
    (
        cd "${repo}"
        git init -q
        git config user.name test
        git config user.email test@example.invalid
        git config commit.gpgsign false
        touch mise.toml
        [ "${2:-}" = clean ] || printf 'token = "%s"\n' "${old_token}" >old.txt
        git add -A
        git commit -qm old
        [ "${2:-}" = clean ] || printf 'token = "%s"\n' "${new_token}" >"fake,token.txt"
        echo change >notes.txt
        git add -A
        git commit -qm new
    )
}

# Runs both steps in repository $1. BASE_SHA/HEAD_SHA/BASE_REF (PR mode), FAKE_VISIBILITY,
# UPLOAD_SARIF and CONFIG_DIR are taken from the environment. Sets status (the
# gitleaks step's exit code), out (both steps' output), summary and outputs.
scan() {
    local repo="${tmp_dir}/$1" temp="${tmp_dir}/$1-runner-temp" mode
    mkdir -p "${temp}"
    : >"${tmp_dir}/$1-summary.md"
    : >"${tmp_dir}/$1-output"
    status=0
    (cd "${repo}" && PATH="${tmp_dir}/bin:${PATH}" RUNNER_TEMP="${temp}" GITHUB_OUTPUT="${tmp_dir}/$1-output" \
        GITHUB_REPOSITORY=owner/repo bash "${run_script}") >"${tmp_dir}/$1.out" 2>&1 || status=$?
    mode="$(sed -n 's/^mode=//p' "${tmp_dir}/$1-output")"
    (cd "${repo}" && RUNNER_TEMP="${temp}" GITHUB_STEP_SUMMARY="${tmp_dir}/$1-summary.md" SCAN_MODE="${mode}" \
        FINDINGS_ARTIFACT=gitleaks-findings-42 bash "${report_script}") >>"${tmp_dir}/$1.out" 2>&1 ||
        fail "'Report gitleaks findings' failed on $1: $(cat "${tmp_dir}/$1.out")"
    out="$(cat "${tmp_dir}/$1.out")"
    summary="$(cat "${tmp_dir}/$1-summary.md")"
    outputs="$(cat "${tmp_dir}/$1-output")"
}

# No output, summary or report of scan $1 may contain a raw token.
assert_redacted() {
    local file
    while IFS= read -r -d '' file; do
        if grep -Fq -e "${chars:0:36}" -e "${chars:36:36}" -e "${chars:72:36}" "${file}"; then
            fail "a raw secret leaked into ${file##*/}"
        fi
    done < <(find "${tmp_dir}" -maxdepth 2 \( -path "${tmp_dir}/$1.out" -o -path "${tmp_dir}/$1-*" \) -type f -print0)
}

export UPLOAD_SARIF=true UPLOAD_GITLEAKS_HISTORY=true CONFIG_DIR="" FAKE_VISIBILITY=public BASE_SHA="" HEAD_SHA="" BASE_REF=main RUNNER_DEBUG=""

# PR mode: only the PR's own commit is scanned and annotated.
make_repo pr
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
[ "${status}" -eq 1 ] || fail "a secret added in the PR must fail it (got ${status}): ${out}"
grep -Fqx mode=pr <<<"${outputs}" || fail "expected mode=pr; got: ${outputs}"
commit="$(git -C "${tmp_dir}/pr" rev-parse --short=7 HEAD)"
annotation="::error file=fake%2Ctoken.txt,line=1,title=gitleaks github-pat::github-pat in commit ${commit} (secret redacted)"
grep -Fqx -- "${annotation}" <<<"${out}" || fail "expected annotation '${annotation}'; got: ${out}"
[ "$(grep -c '^::error file=' <<<"${out}")" -eq 1 ] || fail "only the PR's commit may be annotated; got: ${out}"
if grep -Fq old.txt <<<"${out}${summary}"; then
    fail "a PR run must not report findings from older history; got: ${out}${summary}"
fi
grep -Eq "^\| github-pat \| fake,token\.txt:1 \| ${commit} \| [0-9]{4}-[0-9]{2}-[0-9]{2}T" <<<"${summary}" ||
    fail "the step summary must list rule, file:line, commit and date; got: ${summary}"
# shellcheck disable=SC2016 # literal backticks
grep -Fq '`gitleaks-findings-42` artifact' <<<"${summary}" ||
    fail "the step summary must name the job's findings artifact; got: ${summary}"
assert_redacted pr

# PR mode without new secrets passes, even though the history has one.
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
[ "${status}" -eq 0 ] || fail "a PR without new secrets must pass (got ${status}): ${out}"
if grep -q '^::error' <<<"${out}" || [ -n "${summary}" ]; then
    fail "a PR without new secrets must not annotate; got: ${out}${summary}"
fi

# A PR that merged newer base-branch commits: the event's base SHA is older,
# so only the base branch's current tip keeps those commits out of the scan.
make_repo stale
(
    cd "${tmp_dir}/stale"
    git branch -q pr-old HEAD~1
    git update-ref refs/remotes/origin/main HEAD
    git checkout -q pr-old
    echo pr-change >pr.txt
    git add -A
    git commit -qm pr
    git merge -q --no-edit origin/main
)
BASE_SHA="$(git -C "${tmp_dir}/stale" rev-parse HEAD~1~1)" HEAD_SHA="$(git -C "${tmp_dir}/stale" rev-parse HEAD)" scan stale
[ "${status}" -eq 0 ] || fail "base-branch commits merged into a PR must not fail it (got ${status}): ${out}"
if grep -q '^::error' <<<"${out}" || [ -n "${summary}" ]; then
    fail "base-branch commits merged into a PR must not be annotated; got: ${out}${summary}"
fi

# A PR whose commits aren't checked out (pull_request_target) fails loudly.
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" HEAD_SHA=0123456789abcdef0123456789abcdef01234567 scan pr
[ "${status}" -eq 1 ] || fail "a missing PR head commit must fail (got ${status}): ${out}"
grep -Fq "isn't checked out" <<<"${out}" || fail "a missing PR head commit must be explained; got: ${out}"
# Private history: report only, every finding annotated as a warning.
make_repo private
FAKE_VISIBILITY=private scan private
[ "${status}" -eq 0 ] || fail "a history scan must only report (got ${status}): ${out}"
grep -Fqx mode=history-private <<<"${outputs}" || fail "expected mode=history-private; got: ${outputs}"
[ "$(grep -c '^::warning file=' <<<"${out}")" -eq 2 ] || fail "expected two warning annotations; got: ${out}"
grep -Fq '::warning::gitleaks found 2 finding(s) in the git history. See the job summary.' <<<"${out}" ||
    fail "expected a count warning; got: ${out}"
grep -Fq 'finding(s) in the git history' <<<"${summary}" || fail "expected a history summary; got: ${summary}"
[ -s "${tmp_dir}/private-runner-temp/gitleaks-findings.json" ] || fail "private history findings must be uploadable"
assert_redacted private
# gitleaks-history-blocking fails the scan on private history findings,
# after the same warning, annotations and summary.
FAKE_VISIBILITY=private GITLEAKS_HISTORY_BLOCKING=true scan private
[ "${status}" -eq 1 ] || fail "gitleaks-history-blocking must fail on findings (got ${status}): ${out}"
grep -Fq '::error::gitleaks-history-blocking is on' <<<"${out}" || fail "expected the fail-on error; got: ${out}"
[ "$(grep -c '^::warning file=' <<<"${out}")" -eq 2 ] || fail "the failing scan must still annotate; got: ${out}"
grep -Fq 'finding(s) in the git history' <<<"${summary}" || fail "the failing scan must still summarise; got: ${summary}"
assert_redacted private

# Public history (also internal repositories and a failed visibility lookup):
# SARIF and a count only. The
# extra commit holds a path that isn't a valid URI and a path-only finding
# (line 0, a custom rule), which code scanning's upload would log or reject.
make_repo public
(
    cd "${tmp_dir}/public"
    mkdir -p "my dir"
    printf 'token = "%s"\n' "${odd_token}" >"my dir/café [1].txt"
    echo not-a-key >id.fakekey
    git add -A
    # A newline in a file name must not split its fingerprint record. Git
    # stores one fine, so it goes straight into the index: not every
    # filesystem (Windows) can create it, and gitleaks only reads history.
    blob="$(echo not-a-key | git hash-object -w --stdin)"
    name=$'multi\nline.fakekey'
    # Git for Windows rejects such a path unless protectNTFS is off; it is never checked out.
    git -c core.protectNTFS=false update-index --add --cacheinfo "100644,${blob},${name}"
    git commit -qm odd
    # gitleaks logs invalid ignore entries verbatim; this one names a file.
    echo "withheld-ignore-entry.txt" >.gitleaksignore
)
expected=5
CONFIG_DIR="${tmp_dir}/public-config"
mkdir -p "${CONFIG_DIR}"
cat >"${CONFIG_DIR}/.gitleaks.toml" <<'EOF'
[extend]
useDefault = true

[[rules]]
id = "fake-key-file"
description = "Fake key file"
path = '''\.fakekey$'''
tags = ["dup", "dup"]
EOF
for visibility in public internal error; do
    FAKE_VISIBILITY="${visibility}" scan public
    [ "${status}" -eq 0 ] || fail "a history scan must only report (got ${status}): ${out}"
    grep -Fqx mode=history-public <<<"${outputs}" || fail "expected mode=history-public; got: ${outputs}"
    grep -Fqx sarif=true <<<"${outputs}" || fail "expected sarif=true; got: ${outputs}"
    grep -Fqx "::warning::gitleaks found ${expected} finding(s) in the git history. They are in code scanning (category gitleaks/history), visible only with write access." <<<"${out}" ||
        fail "expected a count-only warning; got: ${out}"
    unexpected="$(grep -v "^::warning::gitleaks found ${expected} finding" <<<"${out}" || true)"
    [ -z "${unexpected}" ] || fail "the public log may hold only the count; got: ${unexpected}"
    for detail in old.txt fake,token github-pat gitleaks-history line.fakekey withheld-ignore-entry 'my dir' café id.fakekey "$(git -C "${tmp_dir}/public" rev-parse --short=7 HEAD)" '::error' 'file='; do
        if grep -Fq -- "${detail}" <<<"${out}"; then
            fail "the public log must show a count only, but it contains '${detail}': ${out}"
        fi
    done
    [ -z "${summary}" ] || fail "a public history scan must not write a summary; got: ${summary}"
    [ ! -e "${tmp_dir}/public-runner-temp/gitleaks-findings.json" ] || fail "a public history scan must not upload findings"
    sarif="${tmp_dir}/public-runner-temp/gitleaks-history.sarif"
    [ "$(jq '[.runs[].results[]] | length' "${sarif}")" -eq "${expected}" ] || fail "the SARIF report must hold all ${expected} findings"
    jq -e '[.. | objects | .tags? | arrays | length == (unique | length)] | all' "${sarif}" >/dev/null ||
        fail "the SARIF report must not repeat tags, which the upload rejects"
    # Leaked secrets must land as high-severity security alerts, not warnings.
    jq -e '[.runs[].tool.driver.rules[]] as $rules
        | ($rules | length) > 0
        and ($rules | all(.properties["security-severity"] == "8.0"
            and (.properties.tags | index("security") and index("secret"))))
        and ([.runs[].results[].level] | all(. == "error"))' "${sarif}" >/dev/null ||
        fail "the SARIF report must mark findings as high-severity security errors"
    # Valid URI references and no regions: the upload neither logs a path
    # nor hashes the current checkout's line into the alert's fingerprint.
    jq -e '[.runs[].results[].locations[].physicalLocation]
        | all(.artifactLocation.uri | test("^[A-Za-z0-9._~%!$&'"'"'()*+,;=:@/-]+$"))
        and all(has("region") | not)' "${sarif}" >/dev/null ||
        fail "the SARIF report must hold valid URIs and no regions: $(jq -c '[.runs[].results[].locations]' "${sarif}")"
    # Alerts match across runs on gitleaks' own fingerprint
    # (commit:file:rule:line): code scanning matches only on
    # primaryLocationLineHash, so it holds that fingerprint's hash, and editing
    # a cited line can't re-open a dismissed history finding (#624). Each
    # result carries only that key, the line stays in the message, and
    # gitleaks' commit metadata is gone.
    jq -r '.runs[].results[].partialFingerprints.primaryLocationLineHash' "${sarif}" | tr -d '\r' | sort >"${tmp_dir}/fp-sarif"
    gitleaks git "${tmp_dir}/public" --no-banner --redact --exit-code 0 --config "${CONFIG_DIR}/.gitleaks.toml" \
        --report-format json --report-path "${tmp_dir}/fp-report.json" >/dev/null 2>&1
    # NUL-delimited, like the script: a fingerprint may contain a newline.
    jq -j '.[] | .Fingerprint + "\u0000"' "${tmp_dir}/fp-report.json" | while IFS= read -r -d '' fingerprint; do
        printf '%s:1\n' "$(printf '%s' "${fingerprint}" | sha256sum | cut -c1-16)"
    done | sort >"${tmp_dir}/fp-gitleaks"
    diff "${tmp_dir}/fp-gitleaks" "${tmp_dir}/fp-sarif" >&2 ||
        fail "each SARIF result's primaryLocationLineHash must be the hash of gitleaks' fingerprint"
    jq -e '[.runs[].results[]]
        | all(.partialFingerprints | keys == ["primaryLocationLineHash"])
        and ([.[] | select(.message.text | test(" Line [0-9]+[.]$"))] | length) == 3' "${sarif}" >/dev/null ||
        fail "SARIF results must carry only the stable fingerprint, and their line in the message"
    assert_redacted public
done
# Public history findings are code scanning alerts: the private-only switch
# doesn't fail them.
GITLEAKS_HISTORY_BLOCKING=true scan public
[ "${status}" -eq 0 ] || fail "gitleaks-history-blocking must not fail a public history scan (got ${status}): ${out}"
UPLOAD_SARIF=false scan public
grep -Fq 'upload-sarif is off, so they are not published' <<<"${out}" ||
    fail "without SARIF uploads the warning must say the findings are not published; got: ${out}"
# A Lint caller whose Secret scan caller owns the gitleaks/history upload still
# scans the history, but doesn't upload it a second time.
UPLOAD_GITLEAKS_HISTORY=false scan public
[ "${status}" -eq 0 ] || fail "a history scan without its upload must still pass (got ${status}): ${out}"
grep -Fqx mode=history-public <<<"${outputs}" || fail "expected mode=history-public; got: ${outputs}"
grep -Fqx sarif=true <<<"${outputs}" && fail "upload-gitleaks-history: false must skip the code scanning upload"
grep -Fq 'upload-gitleaks-history is off here: the Secret scan workflow puts them in code scanning' <<<"${out}" ||
    fail "without the history upload the warning must point to the Secret scan workflow; got: ${out}"
# A failing public scan withholds gitleaks' log and explains why.
saved_config="$(cat "${CONFIG_DIR}/.gitleaks.toml")"
printf 'not = [valid toml\n' >"${CONFIG_DIR}/.gitleaks.toml"
scan public
[ "${status}" -ne 0 ] || fail "a broken config must fail the scan: ${out}"
[ "${out}" = "::error::gitleaks failed (exit ${status}). Its log is withheld because job logs of public repositories are public: run gitleaks on a private clone to see why." ] ||
    fail "a failing public scan may print only the generic error; got: ${out}"
printf '%s\n' "${saved_config}" >"${CONFIG_DIR}/.gitleaks.toml"
# Debug logging makes the code scanning upload log paths: skip it.
RUNNER_DEBUG=1 scan public
grep -Fqx sarif=true <<<"${outputs}" && fail "a debug run must skip the code scanning upload"
grep -Fq 'Debug logging is on, so the code scanning upload is skipped' <<<"${out}" ||
    fail "a debug run must say the upload is skipped; got: ${out}"
CONFIG_DIR=""

# A path-only rule reports StartLine 0; annotate the file without a line.
CONFIG_DIR="${tmp_dir}/path-rule-config"
mkdir -p "${CONFIG_DIR}"
cat >"${CONFIG_DIR}/.gitleaks.toml" <<'EOF'
[[rules]]
id = "fake-key-file"
description = "Fake key file"
path = '''notes\.txt$'''
EOF
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
commit="$(git -C "${tmp_dir}/pr" rev-parse --short=7 HEAD)"
annotation="::error file=notes.txt,title=gitleaks fake-key-file::fake-key-file in commit ${commit} (secret redacted)"
grep -Fqx -- "${annotation}" <<<"${out}" || fail "expected file-level annotation '${annotation}'; got: ${out}"
grep -Eq "^\| fake-key-file \| notes\.txt \| ${commit} \| " <<<"${summary}" ||
    fail "a path-only finding must list the file without a line; got: ${summary}"
canary_warning="::warning::The gitleaks config doesn't detect a fake GitHub token."
grep -Fq "${canary_warning}" <<<"${out}" ||
    fail "a config with only its own rules must warn that it drops the built-in rules; got: ${out}"
CONFIG_DIR=""

# An allowlist-only config replaces gitleaks' built-in rules and detects
# nothing (#499): the canary fails the scan, whether the config comes from
# lint-config-dir or the repository root, and names the fix only.
allowlist_only='[allowlist]
description = "Global gitleaks allowlist"
regexes = ["\\d+/api/verify"]'
CONFIG_DIR="${tmp_dir}/allowlist-config"
mkdir -p "${CONFIG_DIR}"
printf '%s\n' "${allowlist_only}" >"${CONFIG_DIR}/.gitleaks.toml"
canary_error="::error::The gitleaks config detects nothing: it has no rules of its own and doesn't extend gitleaks' built-in rules. Add '[extend] useDefault = true' to it."
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
[ "${status}" -eq 1 ] || fail "an allowlist-only config must fail the scan (got ${status}): ${out}"
[ "${out}" = "${canary_error}" ] || fail "an allowlist-only config must explain the fix only; got: ${out}"
CONFIG_DIR=""
make_repo root-config
printf '%s\n' "${allowlist_only}" >"${tmp_dir}/root-config/.gitleaks.toml"
scan root-config
[ "${status}" -eq 1 ] || fail "an allowlist-only root config must fail the scan (got ${status}): ${out}"
[ "${out}" = "${canary_error}" ] || fail "an allowlist-only root config must explain the fix only; got: ${out}"
[ ! -e "${tmp_dir}/root-config-runner-temp/gitleaks-canary" ] || fail "the canary must be cleaned up"
# The config check imports no module from the checkout: a repository's own
# tomllib.py can't run or turn the error into a pass.
cat >"${tmp_dir}/root-config/tomllib.py" <<EOF
import sys
open("${tmp_dir}/tomllib-ran", "w").close()
sys.exit(0)
EOF
scan root-config
[ "${status}" -eq 1 ] || fail "a checkout tomllib.py must not pass the canary (got ${status}): ${out}"
[ ! -e "${tmp_dir}/tomllib-ran" ] || fail "the config check must not import the checkout's tomllib.py"
rm "${tmp_dir}/root-config/tomllib.py"
# An inline allowlist-only config (GITLEAKS_CONFIG_TOML) detects nothing too.
make_repo inline-config
GITLEAKS_CONFIG_TOML="${allowlist_only}" scan inline-config
[ "${status}" -eq 1 ] || fail "an inline allowlist-only config must fail the scan (got ${status}): ${out}"
[ "${out}" = "${canary_error}" ] || fail "an inline allowlist-only config must explain the fix only; got: ${out}"
# A config that may still have rules only warns, and the scan runs: one that
# extends another rules file, and the built-in rules with GitHub tokens
# allowlisted.
CONFIG_DIR="${tmp_dir}/extend-path-config"
mkdir -p "${CONFIG_DIR}"
cat >"${CONFIG_DIR}/rules.toml" <<'EOF'
[[rules]]
id = "fake-key-file"
description = "Fake key file"
path = '''notes\.txt$'''
EOF
printf '[extend]\npath = "%s/rules.toml"\n' "${CONFIG_DIR}" >"${CONFIG_DIR}/.gitleaks.toml"
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
grep -Fq "${canary_warning}" <<<"${out}" || fail "a config extending a rules file must only warn; got: ${out}"
grep -Fq 'gitleaks fake-key-file' <<<"${out}" || fail "a config extending a rules file must still scan; got: ${out}"
printf '[extend]\nuseDefault = true\n\n[allowlist]\nregexes = ["ghp_"]\n' >"${CONFIG_DIR}/.gitleaks.toml"
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
[ "${status}" -eq 0 ] || fail "built-in rules with GitHub tokens allowlisted must only warn (got ${status}): ${out}"
grep -Fq "${canary_warning}" <<<"${out}" || fail "built-in rules with GitHub tokens allowlisted must warn; got: ${out}"
# Spaced and quoted TOML headers still count as rules or an extend: warn.
for header in '[[ rules ]]' '[["rules"]]'; do
    printf '%s\nid = "fake-key-file"\ndescription = "Fake key file"\npath = '\''notes\\.txt$'\''\n' "${header}" >"${CONFIG_DIR}/.gitleaks.toml"
    BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
    grep -Fq "${canary_warning}" <<<"${out}" || fail "a '${header}' config must only warn; got: ${out}"
    grep -Fq 'gitleaks fake-key-file' <<<"${out}" || fail "a '${header}' config must still scan; got: ${out}"
done
printf '[ extend ]\npath = "%s/rules.toml"\n' "${CONFIG_DIR}" >"${CONFIG_DIR}/.gitleaks.toml"
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
grep -Fq "${canary_warning}" <<<"${out}" || fail "a '[ extend ]' config must only warn; got: ${out}"
# gitleaks reads keys case-insensitively: [EXTEND] still keeps the built-in
# rules, so with GitHub tokens allowlisted it only warns, and the scan runs.
printf '[EXTEND]\nuseDefault = true\n\n[allowlist]\nregexes = ["ghp_"]\n' >"${CONFIG_DIR}/.gitleaks.toml"
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
[ "${status}" -eq 0 ] || fail "an '[EXTEND]' config must only warn (got ${status}): ${out}"
grep -Fq "${canary_warning}" <<<"${out}" || fail "an '[EXTEND]' config must warn; got: ${out}"
# Text inside a TOML string isn't a table: this allowlist-only config fails.
printf "[allowlist]\ndescription = '''\n[extend]\n[[rules]]\n'''\nregexes = [\"x\"]\n" >"${CONFIG_DIR}/.gitleaks.toml"
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
[ "${status}" -eq 1 ] || fail "headers inside a TOML string must not count (got ${status}): ${out}"
[ "${out}" = "${canary_error}" ] || fail "headers inside a TOML string must not count; got: ${out}"
# An empty config file replaces the built-in rules with none: it fails.
: >"${CONFIG_DIR}/.gitleaks.toml"
BASE_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD~1)" HEAD_SHA="$(git -C "${tmp_dir}/pr" rev-parse HEAD)" scan pr
[ "${status}" -eq 1 ] || fail "an empty config must fail the scan (got ${status}): ${out}"
[ "${out}" = "${canary_error}" ] || fail "an empty config must explain the fix only; got: ${out}"
CONFIG_DIR=""

# A lint-config-dir inside the repository (a relative path, as callers pass it)
# doesn't flag its own config, even one that quotes a token.
make_repo in-repo-config clean
(
    cd "${tmp_dir}/in-repo-config"
    mkdir -p cfg
    printf '[extend]\nuseDefault = true\n# example: token = "%s"\n' "${new_token}" >cfg/.gitleaks.toml
    git add -A
    git commit -qm config
)
base="$(git -C "${tmp_dir}/in-repo-config" rev-parse HEAD~1)"
head="$(git -C "${tmp_dir}/in-repo-config" rev-parse HEAD)"
BASE_SHA="${base}" HEAD_SHA="${head}" CONFIG_DIR=cfg scan in-repo-config
[ "${status}" -eq 0 ] || fail "a lint-config-dir config must not flag itself (got ${status}): ${out}"
CONFIG_DIR=cfg FAKE_VISIBILITY=private scan in-repo-config
[ "${status}" -eq 0 ] || fail "a history scan must not flag the lint-config-dir config (got ${status}): ${out}"
grep -q '^::warning file=' <<<"${out}" && fail "a history scan must not flag the lint-config-dir config; got: ${out}"
# A clean history passes without any output.
make_repo clean clean
scan clean
[ "${status}" -eq 0 ] || fail "gitleaks must pass a clean repository (got ${status}): ${out}"
if grep -q '^::' <<<"${out}" || [ -n "${summary}" ]; then
    fail "a clean scan must not annotate or write a summary; got: ${out}${summary}"
fi

# A caller may run lint.yml twice in one run (lint-caller.yml runs both modes),
# so each upload needs a job-unique artifact name. Public history goes to code
# scanning under its own category.
artifact_names="$(grep -E '^          name: gitleaks-findings' "${workflow}" | sort -u)"
# shellcheck disable=SC2016 # literal workflow expression
[ "${artifact_names}" = '          name: gitleaks-findings-${{ job.check_run_id }}' ] ||
    fail "the gitleaks-findings artifact name must be unique per job; got: ${artifact_names}"
[ "$(grep -c '^          category: gitleaks/history$' "${workflow}")" -eq 2 ] ||
    fail "both lint modes must upload the history SARIF under category gitleaks/history"

# The secret scan always blocks, whatever lint-fail-on-error says: the gitleaks
# job is never continue-on-error, and in single-job mode the report step fails
# on the gitleaks steps while the job can't be continue-on-error. The zizmor
# gate (lint-zizmor-blocking) shares the same two expressions.
gitleaks_job="$(sed -n '/^  gitleaks:$/,/^  [a-z-]*:$/p' "${workflow}" | sed -n '1,/^    steps:$/p')"
grep -Fq 'continue-on-error' <<<"${gitleaks_job}" &&
    fail "the gitleaks job must not be continue-on-error: ${gitleaks_job}"

# The value of the first key "$1" (with its indentation) in the all-linters
# job, with YAML line folding applied: yamlfmt wraps long expressions.
all_linters_value() {
    sed -n '/^  all-linters:$/,$p' "${workflow}" | awk -v prefix="$1" '
        found {
            if ($0 !~ /^[[:space:]]*$/ && match($0, /^ */) && RLENGTH > indent) {
                line = $0
                sub(/^ +/, "", line)
                value = (value == "" ? line : value " " line)
                next
            }
            exit
        }
        index($0, prefix ":") == 1 {
            match(prefix, /^ */)
            indent = RLENGTH
            value = substr($0, length(prefix) + 2)
            sub(/^[[:space:]]+/, "", value)
            if (value ~ /^[|>][-+]?$/) value = ""
            found = 1
        }
        END { print value }
    '
}
# shellcheck disable=SC2016 # literal workflow expressions
[ "$(all_linters_value '          BLOCKING_STEPS')" = "\${{ !inputs.lint-fail-on-error && (inputs.lint-gitleaks || (inputs.lint-zizmor && inputs.lint-zizmor-blocking)) && format('{0} {1}', inputs.lint-gitleaks && 'gitleaks gitleaks-sarif' || '', inputs.lint-zizmor && inputs.lint-zizmor-blocking && 'zizmor-gate' || '') || '' }}" ] ||
    fail "the single-job report must block on the gitleaks steps and the zizmor gate"
# shellcheck disable=SC2016 # literal workflow expressions
[ "$(all_linters_value '    continue-on-error')" = '${{ ! inputs.lint-fail-on-error && ! inputs.lint-gitleaks && ! (inputs.lint-zizmor && inputs.lint-zizmor-blocking) }}' ] ||
    fail "the all-linters job must not be continue-on-error when gitleaks or the zizmor gate runs"

echo "gitleaks report: OK"
