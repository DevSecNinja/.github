#!/usr/bin/env bash
#
# Scans infrastructure as code with checkov.
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: UPLOAD_SARIF: write SARIF for code scanning instead of gating on the exit code.

set -eo pipefail

bash "$(dirname "${BASH_SOURCE[0]}")/require-mise-tool.sh" checkov
if [ "${UPLOAD_SARIF}" = "true" ]; then
    sarif="${RUNNER_TEMP}/results_sarif.sarif"
    # Findings go to code scanning, so their exit code doesn't fail the step.
    # checkov writes a report even with nothing to scan: without a valid one
    # it crashed, which must not pass as a clean scan.
    mise exec -- checkov -d . --output sarif --output-file-path "${RUNNER_TEMP}" || true
    if ! jq -e '.version == "2.1.0" and (.runs | type == "array")' "${sarif}" >/dev/null 2>&1; then
        echo "::error::checkov wrote no valid SARIF report, so it didn't scan: see its log above."
        exit 1
    fi
else
    # No GitHub Advanced Security: gate on exit code with console output.
    mise exec -- checkov -d . --compact --quiet
fi
