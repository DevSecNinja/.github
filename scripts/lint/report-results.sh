#!/usr/bin/env bash
#
# Summarises the single-job mode's linter steps and fails on any failure.
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: STEP_RESULTS (toJSON(steps)), JOB_STATUS (job.status), BLOCKING_STEPS:
# when set, the space-separated step IDs whose failure fails the job; other
# failed steps are reported as warnings.

set -euo pipefail

{
    echo "### Lint results"
    echo ""
    echo "| Step | Outcome |"
    echo "| ---- | ------- |"
    jq -r 'to_entries[] | "| `\(.key)` | \(.value.outcome) |"' <<<"${STEP_RESULTS}"
} >>"${GITHUB_STEP_SUMMARY}"

# A setup step (validation, checkout, mise install) has no id, so it
# is missing from STEP_RESULTS; when one fails, every linter after it
# is skipped and only the job status tells.
if [ "${JOB_STATUS}" = "failure" ]; then
    echo "::error::A setup step failed before the linters could run; see the job log above."
    exit 1
fi

failed="$(jq -r 'to_entries[] | select(.value.outcome == "failure") | .key' <<<"${STEP_RESULTS}")"
if [ -n "${failed}" ]; then
    status=0
    while IFS= read -r step; do
        # With BLOCKING_STEPS set (lint-fail-on-error off), only those steps
        # fail the job: the secret scan always blocks, other linters report.
        if [ -z "${BLOCKING_STEPS:-}" ] || [[ " ${BLOCKING_STEPS} " == *" ${step} "* ]]; then
            echo "::error::Lint step '${step}' failed; see its log above."
            status=1
        else
            echo "::warning::Lint step '${step}' failed; see its log above. It doesn't fail the job: lint-fail-on-error is off."
        fi
    done <<<"${failed}"
    [ "${status}" -eq 0 ] || exit 1
    echo "Only non-blocking linters failed."
    exit 0
fi

echo "All enabled linters passed."
