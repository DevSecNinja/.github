#!/usr/bin/env bash
#
# Arms GitHub auto-merge (squash) on the config-sync PR (job sync of
# .github/workflows/config-sync.yml), so it merges once the base branch's
# required checks pass. It uses the GraphQL mutation instead of
# `gh pr merge --auto`, which merges a PR at once when nothing blocks it.
# GitHub refuses auto-merge on a branch without required status checks, or
# when the repository doesn't allow auto-merge; that only logs a notice and
# leaves the PR for a manual merge. Any other error warns. Neither fails the
# sync: the PR is open either way.
# Env: GH_TOKEN, GH_REPO, PR_NUMBER.

set -euo pipefail

if [ -z "${PR_NUMBER:-}" ]; then
    echo "No sync PR, so there is nothing to auto-merge."
    exit 0
fi

notice() {
    echo "::notice title=Config sync PR not auto-merged::$1 Merge #${PR_NUMBER} by hand, or protect the default branch with required status checks (and allow auto-merge) so the next sync PR merges itself."
}

# shellcheck disable=SC2016 # GraphQL variables, not shell expansions.
mutation='mutation($id: ID!) {
  enablePullRequestAutoMerge(input: {pullRequestId: $id, mergeMethod: SQUASH}) {
    pullRequest { number }
  }
}'

if ! pr_id="$(gh pr view "${PR_NUMBER}" --json id --jq .id 2>&1)"; then
    echo "::warning title=Config sync PR not auto-merged::Could not look up #${PR_NUMBER}: ${pr_id}"
    exit 0
fi

if output="$(gh api graphql -f query="${mutation}" -f id="${pr_id}" 2>&1)"; then
    echo "Auto-merge (squash) is armed on #${PR_NUMBER}; it merges once the required checks pass."
    exit 0
fi

shopt -s nocasematch
case "${output}" in
*"protected branch rules"*)
    notice "The base branch has no required status checks, so GitHub can't auto-merge it."
    ;;
*"clean status"*)
    notice "GitHub reports the PR as mergeable now, with no required check left to wait for."
    ;;
*"not allowed for this repository"*)
    notice "The repository doesn't allow auto-merge (Settings > General > Allow auto-merge)."
    ;;
*)
    echo "::warning title=Config sync PR not auto-merged::Could not enable auto-merge on #${PR_NUMBER}: ${output//$'\n'/ }"
    ;;
esac
