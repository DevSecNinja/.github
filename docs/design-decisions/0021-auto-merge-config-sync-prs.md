# ADR 0021: Auto-merge config-sync pull requests

## Status

Accepted.

## Context

`config-sync.yml` opens a `chore: sync config files from central repo` PR in
every repository whose synced files drift from `config-sync/files/`. Those PRs
waited for a manual merge, and in December 2026 ten of them had been open and
green for three to five weeks.

A waiting sync PR is not harmless. Central changes often need both halves:
v6.3.0 of the reusable workflows ships ShellCheck 0.12.0, which rejects the old
`.shellcheckrc` (`severity=style`, SC1107). The new `.shellcheckrc` only
arrives through the sync PR, so until it merged, each repository's Renovate PR
that bumps the central workflows to v6.3.0 failed `shellcheck`, and with it the
weekly group of every other non-major update.

Renovate's own updates already merge themselves after their checks pass
([ADR 0004](0004-automerge-non-major-after-soak.md)).

## Decision

1. **The sync job arms GitHub auto-merge (squash) on the PR it opens or
   updates** (`scripts/config-sync/enable-auto-merge.sh`), with the same App
   token that opened it. The PR merges once the default branch's required
   checks pass. A new sync run replaces the branch, and the step arms the PR
   again.
2. **Only where the base branch requires status checks**, through a ruleset
   or classic branch protection. GitHub also allows auto-merge when only
   reviews are required; the PR would then merge on approval with CI still
   running.
3. **The GraphQL `enablePullRequestAutoMerge` mutation, not `gh pr merge
   --auto`.** The CLI merges a PR at once when nothing blocks it, which on an
   unprotected branch would merge the sync before its CI ran.
4. **Refusals don't fail the job.** A base branch without required status
   checks, a repository that doesn't allow auto-merge, or GitHub refusing the
   mutation ("does not have required protected branch rules") logs a notice
   and leaves the PR for a manual merge. Any other error logs a warning. The
   PR is open either way, so failing the job would only add noise.
5. **Opt-out:** the `auto-merge` input (default `true`). A repository that
   wants to review every sync sets it to `false`; the next sync that updates
   the PR then disarms auto-merge that an earlier run armed.

## Alternatives considered

- **A new `auto-merge` input on the `open-pr` action.** Other callers could
  use it too, but `config-sync.yml` pins `open-pr` by SHA, so the workflow
  could only use it after a release and a pin bump. A later change can move
  the step into `open-pr`.
- **Merge directly with the App token.** Rejected: it would skip the
  repository's CI and branch protection.
- **Keep manual merges.** Rejected: the December 2026 backlog showed that the
  PRs wait for weeks and block Renovate's batches in the meantime.

## Consequences

- In repositories with required status checks, sync PRs merge without owner
  action once CI passes. A change that breaks a repository's CI still stops
  its PR.
- Repositories without required checks are unchanged apart from the notice;
  rulesets with required checks enable auto-merge there.
- PRs opened with the `GITHUB_TOKEN` fallback run no CI, so their required
  checks never report and auto-merge waits. That fallback already needed
  attention ([ADR 0011](0011-single-automation-github-app.md)).
