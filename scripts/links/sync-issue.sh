#!/usr/bin/env bash
#
# Keeps the one rolling broken-links issue of a repository, for the scheduled
# run of .github/workflows/links.yml. Inputs (env): GH_REPO, LABEL (default
# broken-links), EXIT_CODE (lychee's), REPORT (lychee's Markdown report),
# RUN_URL, REF_NAME (the checked branch; only the default branch's run touches
# the issue); GH_TOKEN for gh.
#
# The issue is the open issue with label $LABEL whose body holds the marker
# `<!-- broken-links -->` (the pattern of scripts/ci-failure-issue/sync.sh).
# Broken links (exit code 2) open it or replace its body with the new report;
# a clean run (0) closes it. Any other exit code, or 2 without a report summary
# (lychee's code for a bad argument too), is a lychee error, not a link result:
# the step fails, so the run shows up as a CI failure instead.

# Backticks in the issue text are Markdown code spans, not command substitution.
# shellcheck disable=SC2016

set -euo pipefail

: "${GH_REPO:?}" "${EXIT_CODE:?}" "${RUN_URL:?}"
LABEL="${LABEL:-broken-links}"
REPORT="${REPORT:-}"
# GitHub caps an issue body at 65536 characters; leave room for the frame.
MAX_REPORT="${MAX_REPORT:-60000}"

if [[ ! "${LABEL}" =~ ^[a-z0-9-]+$ ]]; then
    echo "::error::label must be lowercase letters, digits and hyphens, got '${LABEL}'"
    exit 1
fi

case "${EXIT_CODE}" in
0) ;;
2)
    # lychee also exits 2 on a bad argument, before it checks anything; only a
    # run with a report summary found broken links.
    if [[ ! -f "${REPORT}" ]] || ! grep -q '^# Summary' "${REPORT}"; then
        echo "::error::lychee exited with code 2 without a report (a bad argument?); see the log above."
        exit 1
    fi
    ;;
*)
    echo "::error::lychee exited with code ${EXIT_CODE} (an error, not a link result); see the log above."
    exit 1
    ;;
esac

repo="$(gh api "repos/${GH_REPO}" --jq '[.has_issues, .default_branch] | @tsv')"
IFS=$'\t' read -r has_issues default_branch <<<"${repo}"
if [[ "${has_issues}" != true ]]; then
    echo "::warning::Issues are off in ${GH_REPO}; the job summary holds the report."
    exit 0
fi
# A manual run on another branch must not rewrite the default branch's issue.
if [[ -n "${REF_NAME:-}" && "${REF_NAME}" != "${default_branch}" ]]; then
    echo "::notice::${REF_NAME} isn't the default branch (${default_branch}); the job summary holds the report."
    exit 0
fi

marker="<!-- broken-links -->"
body_file="$(mktemp)"
trap 'rm -f "${body_file}"' EXIT

# The number of the open issue, or nothing. The REST list (not search) sees an
# issue the moment it exists; a missing label lists none.
find_issue() {
    gh api --paginate "repos/${GH_REPO}/issues?labels=${LABEL}&state=open&per_page=100" |
        jq -rs --arg marker "${marker}" \
            '[.[][] | select(.pull_request == null) | select((.body // "") | contains($marker))][0].number // empty'
}

ensure_label() {
    if ! gh api "repos/${GH_REPO}/labels/${LABEL}" >/dev/null 2>&1; then
        if gh label create "${LABEL}" --color d93f0b \
            --description "The scheduled link check found broken links" >/dev/null 2>&1; then
            echo "Created label ${LABEL}."
        else
            gh api "repos/${GH_REPO}/labels/${LABEL}" >/dev/null
        fi
    fi
}

write_body() {
    echo "${marker}"
    printf 'The scheduled link check found broken links. Last checked by [this run](%s).\n\n' "${RUN_URL}"
    # Whole lines only, so the report never ends inside a link or a multi-byte character.
    awk -v max="${MAX_REPORT}" '{ size += length($0) + 1; if (size > max) { truncated = 1; exit } print }
        END { if (truncated) print "\n_The report is truncated; the run has the full report._" }' "${REPORT}"
    echo
    echo "This issue is updated on every scheduled run and closes when every link passes again."
    echo 'To skip a false positive, add its URL to `exclude` in the repository'\''s `lychee.toml`. Without one, start from a copy of the [shared config](https://github.com/DevSecNinja/.github/blob/main/scripts/links/lychee.toml): a repository config replaces it entirely.'
    echo "Opened by [links](https://github.com/DevSecNinja/.github/blob/main/.github/workflows/links.yml)."
}

issue="$(find_issue)"

if [[ "${EXIT_CODE}" == 0 ]]; then
    if [[ -z "${issue}" ]]; then
        echo "Every link passes; no open ${LABEL} issue."
        exit 0
    fi
    gh issue close "${issue}" --reason completed --comment "Every link passes again: [run](${RUN_URL})." >/dev/null
    echo "Closed #${issue}: every link passes."
    exit 0
fi

write_body >"${body_file}"
if [[ -n "${issue}" ]]; then
    gh issue edit "${issue}" --body-file "${body_file}" >/dev/null
    echo "Updated #${issue} with the latest report."
    exit 0
fi
ensure_label
url="$(gh issue create --title "Broken links found by the link check" --label "${LABEL}" --body-file "${body_file}")"
echo "Opened ${url}."
