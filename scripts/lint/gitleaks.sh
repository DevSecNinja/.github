#!/usr/bin/env bash
#
# Scans for secrets with gitleaks (#501, #520, #525).
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: CONFIG_DIR, BASE_SHA, HEAD_SHA, BASE_REF, UPLOAD_SARIF, UPLOAD_GITLEAKS_HISTORY, GITLEAKS_HISTORY_BLOCKING,
# GH_TOKEN; writes mode= and
# sarif= to GITHUB_OUTPUT.

set -eo pipefail

bash "$(dirname "${BASH_SOURCE[0]}")/require-mise-tool.sh" gitleaks
# Config paths stay relative to the workspace, as gitleaks is given them: it
# skips a config file it scans when the file is named .gitleaks.toml or the
# --config path matches the scanned one, which an absolute path wouldn't.
config_args=()
canary_args=()
config_file=""
if [ -n "${CONFIG_DIR}" ] && [ -f "${CONFIG_DIR}/.gitleaks.toml" ]; then
    config_file="${CONFIG_DIR}/.gitleaks.toml"
    config_args=(--config "${config_file}")
    canary_args=("${config_args[@]}")
elif [ -n "${GITLEAKS_CONFIG:-}" ]; then
    config_file="${GITLEAKS_CONFIG}"
elif [ -z "${GITLEAKS_CONFIG_TOML:-}" ] && [ -f .gitleaks.toml ]; then
    # The scans find it on their own; the canary scan reads another
    # directory and needs it named.
    config_file=.gitleaks.toml
    canary_args=(--config "${config_file}")
fi

# Canary: the config must still detect a fake GitHub token. A config without
# `[extend] useDefault = true` replaces gitleaks' built-in rules, so an
# allowlist-only file detects nothing and every scan passes (#499). The token
# is random, kept outside the workspace and redacted.
canary_dir="${RUNNER_TEMP}/gitleaks-canary"
mkdir -p "${canary_dir}/src"
chars="$(head -c 4096 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9')"
printf 'token = "ghp_%s"\n' "${chars:0:36}" >"${canary_dir}/src/canary.txt"
canary_status=0
mise exec -- gitleaks dir "${canary_dir}/src" --no-banner --redact --exit-code 42 \
    --gitleaks-ignore-path "${canary_dir}/src" --report-format json \
    --report-path "${canary_dir}/report.json" "${canary_args[@]}" >/dev/null 2>&1 || canary_status=$?
rm -rf "${canary_dir}"
if [ "${canary_status}" -eq 0 ]; then
    # Without a selected config gitleaks uses its built-in rules. A selected
    # one, even an empty file, replaces them.
    config_selected=false
    config_text=""
    if [ -n "${config_file}" ]; then
        config_selected=true
        config_text="$(cat "${config_file}")"
    elif [ -n "${GITLEAKS_CONFIG_TOML:-}" ]; then
        config_selected=true
        config_text="${GITLEAKS_CONFIG_TOML}"
    fi
    # Only a selected config with neither rules nor an extend (of the built-in
    # rules or another file) provably has no rules. It is parsed as TOML, so
    # text in strings doesn't count, and its top-level keys are compared
    # case-insensitively, as gitleaks reads them. The runner's Python 3.11+
    # has tomllib; -I keeps the checkout and PYTHON* variables off its import
    # path, so a repository's tomllib.py can't stand in. Others may still
    # detect other secrets, for example with GitHub tokens allowlisted, and a
    # config Python can't parse may too: warn.
    has_rules=0
    if [ "${config_selected}" = true ]; then
        /usr/bin/python3 -I -c '
import sys, tomllib
try:
    keys = {key.lower() for key in tomllib.loads(sys.stdin.read())}
except tomllib.TOMLDecodeError:
    sys.exit(0)
sys.exit(0 if keys & {"rules", "extend"} else 3)' <<<"${config_text}" || has_rules=$?
    fi
    if [ "${has_rules}" -eq 3 ]; then
        echo "::error::The gitleaks config detects nothing: it has no rules of its own and doesn't extend gitleaks' built-in rules. Add '[extend] useDefault = true' to it."
        exit 1
    elif [ "${has_rules}" -ne 0 ]; then
        echo "::error::Couldn't check the gitleaks config, which doesn't detect a fake GitHub token (python3 exit ${has_rules}): see the log above."
        exit 1
    fi
    echo "::warning::The gitleaks config doesn't detect a fake GitHub token. Check that it extends gitleaks' built-in rules ('[extend] useDefault = true') and doesn't allowlist GitHub tokens."
fi
# Any other exit (a broken config) fails the scan below, which explains it.
# --redact keeps the secret out of every report.
report="${RUNNER_TEMP}/gitleaks-report.json"

# Pull requests (and merge queues) scan only their own commits, so
# old history never shows up on an unrelated PR, and a secret added
# in the PR fails it. The next step annotates those findings.
if [ -n "${BASE_SHA}" ] && [ -n "${HEAD_SHA}" ]; then
    echo "mode=pr" >>"${GITHUB_OUTPUT}"
    for sha in "${BASE_SHA}" "${HEAD_SHA}"; do
        if ! git cat-file -e "${sha}^{commit}" 2>/dev/null; then
            echo "::error::Commit ${sha} of this pull request isn't checked out (pull_request_target?), so its commits can't be scanned."
            exit 1
        fi
    done
    # Also skip commits already on the base branch's current tip: the
    # event's base SHA can be older when the PR merged newer commits.
    range="${HEAD_SHA} --not ${BASE_SHA}"
    if base_tip="$(git rev-parse --verify -q "refs/remotes/origin/${BASE_REF#refs/heads/}^{commit}")"; then
        range="${range} ${base_tip}"
    fi
    mise exec -- gitleaks detect --redact --log-opts="${range}" \
        --report-format json --report-path "${report}" "${config_args[@]}"
    exit 0
fi

# Other events (push, schedule, dispatch) scan the full history, so
# new gitleaks rules re-check old commits. This only reports, so the
# findings are triaged as alerts. Job logs of public repositories are
# public: there the findings go only to code scanning, and the log
# shows a count. Internal repositories (logs visible enterprise-wide)
# and a failed visibility lookup count as public.
if [ "$(gh api "repos/${GITHUB_REPOSITORY}" --jq .visibility 2>/dev/null)" = private ]; then
    mode=history-private
    format=json
else
    mode=history-public
    format=sarif
    report="${RUNNER_TEMP}/gitleaks-history.sarif"
fi
echo "mode=${mode}" >>"${GITHUB_OUTPUT}"
status=0
log="${RUNNER_TEMP}/gitleaks-history.log"
mise exec -- gitleaks detect --redact --exit-code 42 \
    --report-format "${format}" --report-path "${report}" "${config_args[@]}" >"${log}" 2>&1 || status=$?
if [ "${mode}" = history-private ]; then
    cat "${log}"
fi
rm -f "${log}"
if [ "${status}" -ne 0 ] && [ "${status}" -ne 42 ]; then
    if [ "${mode}" = history-public ]; then
        # gitleaks' diagnostics can name findings (for example an invalid
        # .gitleaksignore entry), and this log is public: withhold them.
        echo "::error::gitleaks failed (exit ${status}). Its log is withheld because job logs of public repositories are public: run gitleaks on a private clone to see why."
    fi
    exit "${status}"
fi
if [ "${mode}" = history-private ]; then
    count="$(jq length "${report}")"
    where="See the job summary."
else
    # Make the SARIF fit code scanning:
    # - Match alerts across runs on gitleaks' own fingerprint
    #   (commit:file:rule:line, the .gitleaksignore format), which never
    #   changes for a history finding. Code scanning matches only on
    #   primaryLocationLineHash, which the upload would otherwise compute
    #   from the cited line of the current checkout, so any later edit to
    #   that line re-opened a dismissed finding as a new alert (#624). The
    #   key holds a hash of gitleaks' fingerprint instead, in the upload's
    #   "<hash>:<n>" shape.
    # - Drop the region: the upload then leaves that key alone and hashes
    #   no line (a disagreeing line hash would log the path). Alerts are
    #   file-level; the line is kept in the alert message.
    # - Percent-encode paths, which the upload would otherwise log as
    #   invalid URIs.
    # - Without a security-severity, code scanning files the findings as
    #   non-security warnings.
    # Hash each result's gitleaks fingerprint (jq has no hash function),
    # in result order, into a JSON array the next jq call reads. The
    # fingerprints are NUL-terminated: a file name may contain a newline.
    jq -j '.runs[].results[]? | [
      .partialFingerprints.commitSha // "",
      .locations[0].physicalLocation.artifactLocation.uri // "",
      .ruleId, (.locations[0].physicalLocation.region.startLine // 0 | tostring)] | join(":") + "\u0000"' "${report}" |
        while IFS= read -r -d '' fingerprint; do
            printf '%s' "${fingerprint}" | sha256sum | cut -c1-16
        done | jq -R . | jq -s . >"${report}.hashes"
    if [ "$(jq length "${report}.hashes")" -ne "$(jq '[.runs[].results[]?] | length' "${report}")" ]; then
        echo "::error::Could not fingerprint every gitleaks finding; the code scanning upload is skipped."
        exit 1
    fi
    jq --slurpfile hashes "${report}.hashes" '
      # Same result order as above: runs in order, results in order.
      ([.runs | to_entries[] | .key as $run | (.value.results // []) | keys[] | [$run, .]]) as $index
      | reduce range(0; $index | length) as $i (.;
        .runs[$index[$i][0]].results[$index[$i][1]] |= (
          (.locations[0].physicalLocation.region.startLine // 0) as $line
          | .partialFingerprints = {"primaryLocationLineHash": "\($hashes[0][$i]):1"}
          | .message.text += (if $line > 0 then " Line \($line)." else "" end)))
    | (.runs[].results[].locations[]?.physicalLocation) |= (
      .artifactLocation.uri |= (split("/") | map(@uri) | join("/"))
      | del(.region)
    )
    # Leaked secrets are security alerts: high severity, error level.
    | (.runs[].tool.driver.rules[]?.properties) |= ((. // {}) + {"security-severity": "8.0"}
        | .tags = ((.tags // []) + ["security", "secret"]))
    | (.runs[].results[]?.level) = "error"
    # The upload also rejects repeated tags, which gitleaks copies from rules.
    | walk(if type == "object" then (if (.tags | type) == "array" then .tags |= unique else . end) else . end)
  ' "${report}" >"${report}.tmp"
    mv "${report}.tmp" "${report}"
    rm -f "${report}.hashes"
    count="$(jq '[.runs[].results[]] | length' "${report}")"
    where="They are in code scanning (category gitleaks/history), visible only with write access."
    if [ "${UPLOAD_SARIF}" != true ]; then
        where="upload-sarif is off, so they are not published: run gitleaks on a private clone."
    elif [ "${UPLOAD_GITLEAKS_HISTORY:-true}" != true ]; then
        # The repository's Secret scan workflow owns the gitleaks/history upload.
        where="upload-gitleaks-history is off here: the Secret scan workflow puts them in code scanning (category gitleaks/history)."
    elif [ "${RUNNER_DEBUG:-}" = 1 ]; then
        # With debug logging the upload logs file paths it can't fingerprint.
        where="Debug logging is on, so the code scanning upload is skipped: re-run without it."
    else
        echo "sarif=true" >>"${GITHUB_OUTPUT}"
    fi
fi
if [ "${count}" -gt 0 ]; then
    echo "::warning::gitleaks found ${count} finding(s) in the git history. ${where}"
    # The log of a private repository is private: fail the scan, so a new
    # finding isn't left to a warning and a 5-day artifact.
    if [ "${mode}" = history-private ] && [ "${GITLEAKS_HISTORY_BLOCKING:-false}" = true ]; then
        echo "::error::gitleaks-history-blocking is on: rotate each secret, or add the fingerprint of a reviewed false positive to .gitleaksignore."
        exit 1
    fi
fi
