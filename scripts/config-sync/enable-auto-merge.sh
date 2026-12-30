#!/usr/bin/env bash
#
# Arms GitHub auto-merge (squash) on the config-sync PR (job sync of
# .github/workflows/config-sync.yml), so it merges once the base branch's
# required status checks pass. Only a base branch with required status checks
# (a ruleset or classic branch protection) gets it: GitHub also allows
# auto-merge when only reviews are required, and the PR would then merge on
# approval with CI still running. It uses the GraphQL mutation instead of
# `gh pr merge --auto`, which merges a PR at once when nothing blocks it.
# A branch without required checks, a repository that doesn't allow
# auto-merge, or any other refusal only logs a notice or a warning and leaves
# the PR for a manual merge; the sync never fails, as the PR is open either
# way. With AUTO_MERGE=false it disarms auto-merge on the PR instead, so
# turning the input off also stops a PR that an earlier run armed.
# Env: GH_TOKEN, GH_REPO, PR_NUMBER, AUTO_MERGE (default true).

set -euo pipefail

if [ -z "${PR_NUMBER:-}" ]; then
    echo "No sync PR, so there is nothing to auto-merge."
    exit 0
fi

notice() {
    echo "::notice title=Config sync PR not auto-merged::$1 Merge #${PR_NUMBER} by hand, or require status checks on the base branch (and allow auto-merge) so the next sync PR merges itself."
}

warn() {
    echo "::warning title=Config sync PR not auto-merged::${1//$'\n'/ }"
}

if ! pr="$(gh pr view "${PR_NUMBER}" --json id,baseRefName --jq '.id + " " + .baseRefName' 2>&1)"; then
    warn "Could not look up #${PR_NUMBER}: ${pr}"
    exit 0
fi
read -r pr_id base <<<"${pr}"

if [ "${AUTO_MERGE:-true}" != "true" ]; then
    # shellcheck disable=SC2016 # GraphQL variables, not shell expansions.
    gh api graphql -f id="${pr_id}" -f query='mutation($id: ID!) {
  disablePullRequestAutoMerge(input: {pullRequestId: $id}) { pullRequest { number } }
}' >/dev/null 2>&1 || true
    echo "auto-merge is off: #${PR_NUMBER} waits for a manual merge."
    exit 0
fi

# Prints how many status checks the base branch requires, through rulesets
# and through classic branch protection.
required_checks() {
    local branch rules classic
    branch="$(jq -rn --arg b "${base}" '$b | @uri')"
    rules="$(gh api "repos/${GH_REPO}/rules/branches/${branch}" \
        --jq '[.[] | select(.type == "required_status_checks")] | length')" || return 1
    classic="$(gh api "repos/${GH_REPO}/branches/${branch}" \
        --jq '[(.protection.required_status_checks.contexts // [])[], (.protection.required_status_checks.checks // [])[]] | length')" || return 1
    echo $((rules + classic))
}

if ! checks="$(required_checks 2>&1)"; then
    warn "Could not read the required status checks of ${base}: ${checks}"
    exit 0
fi
if [ "${checks}" -eq 0 ]; then
    notice "The base branch ${base} requires no status checks, so the PR could merge before its CI ran."
    exit 0
fi

# shellcheck disable=SC2016 # GraphQL variables, not shell expansions.
mutation='mutation($id: ID!) {
  enablePullRequestAutoMerge(input: {pullRequestId: $id, mergeMethod: SQUASH}) {
    pullRequest { number }
  }
}'

if output="$(gh api graphql -f query="${mutation}" -f id="${pr_id}" 2>&1)"; then
    echo "Auto-merge (squash) is armed on #${PR_NUMBER}; it merges once the required checks pass."
    exit 0
fi

shopt -s nocasematch
case "${output}" in
*"protected branch rules"*)
    notice "GitHub reports that the base branch ${base} has no required protection rules."
    ;;
*"clean status"*)
    notice "GitHub reports the PR as mergeable now, with no required check left to wait for."
    ;;
*"not allowed for this repository"*)
    notice "The repository doesn't allow auto-merge (Settings > General > Allow auto-merge)."
    ;;
*)
    warn "Could not enable auto-merge on #${PR_NUMBER}: ${output}"
    ;;
esac
