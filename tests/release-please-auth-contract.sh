#!/usr/bin/env bash
# shellcheck disable=SC2016 # GitHub expressions and Bash expansions are test literals.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workflow="${repo_root}/.github/workflows/release-please.yml"
caller="${repo_root}/.github/workflows/release-please-caller.yml"
template="${repo_root}/workflow-templates/release-please.yml"
onboarding="${repo_root}/docs/release-please-onboarding.md"
triggers="${repo_root}/docs/workflow-trigger-conventions.md"
architecture="${repo_root}/docs/architecture.md"

fail() {
    echo "error: $*" >&2
    exit 1
}

assert_contains() {
    local file="$1"
    local text="$2"
    grep -Fq -- "${text}" "${file}" || fail "${file} must contain: ${text}"
}

assert_matches_across_lines() {
    local file="$1"
    local pattern="$2"
    grep -zEq -- "${pattern}" "${file}" ||
        fail "${file} must match: ${pattern}"
}

app_id_contract="$(sed -n '/^      app-id:/,/^      app-environment:/p' "${workflow}")"
job_permissions="$(sed -n '/^    permissions:/,/^    outputs:/p' "${workflow}")"
preflight_step="$(sed -n '/      - name: Validate GitHub App credentials/,/      - name: Generate App token/p' "${workflow}")"
token_step="$(sed -n '/      - name: Generate App token/,/      - name: Run release-please/p' "${workflow}")"

# app-id is optional since ADR 0011 (it resolves from the caller's
# AUTOMATION_APP_ID variable), but the job still fails closed without both
# credentials; tests/automation-app-contract.sh exercises the preflight.
grep -Fq 'default: ""' <<<"${app_id_contract}" ||
    fail "app-id must default to empty so AUTOMATION_APP_ID is used"
grep -Fq 'APP_ID: ${{ inputs.app-id || vars.AUTOMATION_APP_ID }}' <<<"${preflight_step}" ||
    fail "preflight must validate the resolved App ID"
grep -Fq 'APP_PRIVATE_KEY: ${{ secrets.app-private-key || secrets.AUTOMATION_APP_PRIVATE_KEY }}' <<<"${preflight_step}" ||
    fail "preflight must validate the resolved private key"

assert_contains "${workflow}" "- name: Validate GitHub App credentials"
assert_contains "${workflow}" '${APP_ID//[[:space:]]/}'
assert_contains "${workflow}" '${APP_PRIVATE_KEY//[[:space:]]/}'
assert_contains "${workflow}" "::error title=GitHub App authentication required::"
assert_contains "${workflow}" "docs/release-please-onboarding.md"
grep -Fq "continue-on-error:" <<<"${preflight_step}" &&
    fail "credential preflight must fail the job"

preflight_line="$(grep -nF -- "- name: Validate GitHub App credentials" "${workflow}" | cut -d: -f1)"
token_line="$(grep -nF -- "- name: Generate App token" "${workflow}" | cut -d: -f1)"
release_line="$(grep -nF -- "- name: Run release-please" "${workflow}" | cut -d: -f1)"
((preflight_line < token_line && token_line < release_line)) ||
    fail "preflight must run before token creation and release-please"

blank_value=$' \t\n'
[[ -z "${blank_value//[[:space:]]/}" ]] ||
    fail "whitespace-only credentials must be rejected"
nonblank_value="  credential  "
[[ -n "${nonblank_value//[[:space:]]/}" ]] ||
    fail "non-empty credentials must pass preflight"

grep -Eq '^[[:space:]]+if:' <<<"${token_step}" &&
    fail "Generate App token must be unconditional"
assert_contains "${workflow}" 'token: ${{ steps.app-token.outputs.token }}'
grep -Eq '^[[:space:]]+token:.*(GITHUB_TOKEN|\|\|)' "${workflow}" &&
    fail "release-please token path must not contain a GITHUB_TOKEN fallback"
assert_contains "${workflow}" "permission-contents: write"
assert_contains "${workflow}" "permission-pull-requests: write"
grep -Fq "issues:" <<<"${job_permissions}" &&
    fail "release job must not request issues permission"

# This repository's caller and the template both pass only the standard
# secret; the App ID resolves from the AUTOMATION_APP_ID variable.
assert_contains "${caller}" 'AUTOMATION_APP_PRIVATE_KEY: ${{ secrets.AUTOMATION_APP_PRIVATE_KEY }}'
assert_contains "${template}" 'AUTOMATION_APP_PRIVATE_KEY: ${{ secrets.AUTOMATION_APP_PRIVATE_KEY }}'
grep -Eq '^[[:space:]]+(app-id|app-private-key):' "${caller}" &&
    fail "${caller} must not map the App credentials explicitly"
grep -Fq 'RELEASE_PLEASE_APP' "${caller}" &&
    fail "${caller} must use the standard AUTOMATION_APP_* names"
grep -Fq 'RELEASE_PLEASE_APP' "${template}" &&
    fail "${template} must use the standard AUTOMATION_APP_* names"

for file in "${onboarding}" "${triggers}"; do
    assert_contains "${file}" "Direct Release Please GitHub Release"
    assert_contains "${file}" "Split tag publisher"
    assert_contains "${file}" "force-tag-creation"
    assert_contains "${file}" "--draft=false"
    assert_contains "${file}" "queue: max"
    # skip-github-release: true creates no tag, so the docs must not claim
    # that Release Please still creates one.
    if grep -Ezq 'still[[:space:]]+creates[[:space:]]+((the|a)[[:space:]]+)?(version[[:space:]]+)?tag' "${file}"; then
        fail "${file} must not claim Release Please creates the tag with skip-github-release: true"
    fi
    assert_contains "${file}" "default for simple consumers"
    assert_matches_across_lines "${file}" \
        'Allow GitHub Actions to create and approve pull[[:space:]]+requests'
done

assert_contains "${onboarding}" '"skip-github-release": false'
assert_contains "${onboarding}" '"force-tag-creation": true'
assert_contains "${triggers}" "skip-github-release: false"
assert_contains "${architecture}" "skip-github-release: false"
assert_contains "${architecture}" "force-tag-creation: true"

echo "Release Please App authentication contract is enforced."
