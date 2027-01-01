#!/usr/bin/env bash
#
# Scans the file system for misconfigurations and secrets with trivy.
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: CONFIG_DIR (its trivy.yaml), UPLOAD_SARIF: write SARIF for code scanning instead of gating on the exit code.

set -eo pipefail

bash "$(dirname "${BASH_SOURCE[0]}")/require-mise-tool.sh" trivy
trivy_args=()
if [ -n "${CONFIG_DIR}" ] && [ -f "${CONFIG_DIR}/trivy.yaml" ]; then
    trivy_args+=(--config "${CONFIG_DIR}/trivy.yaml")
fi
# Reviewed, expiring exceptions (expired_at, statement): trivy reads a
# .trivyignore.yaml only when it is passed with --ignorefile.
if [ -f .trivyignore.yaml ]; then
    trivy_args+=(--ignorefile .trivyignore.yaml)
fi

if [ "${UPLOAD_SARIF}" = "true" ]; then
    sarif="${RUNNER_TEMP}/trivy.sarif"
    # Findings go to code scanning, so their exit code doesn't fail the step.
    # trivy writes a report even with nothing to scan: without a valid one it
    # crashed, which must not pass as a clean scan.
    mise exec -- trivy fs "${trivy_args[@]}" \
        --scanners misconfig,secret \
        --format sarif \
        --output "${sarif}" . || true
    if ! jq -e '.version == "2.1.0" and (.runs | type == "array")' "${sarif}" >/dev/null 2>&1; then
        echo "::error::trivy wrote no valid SARIF report, so it didn't scan: see its log above."
        exit 1
    fi
else
    # No GitHub Advanced Security: gate on exit code with console output.
    mise exec -- trivy fs "${trivy_args[@]}" \
        --scanners misconfig,secret \
        --exit-code 1 .
fi
