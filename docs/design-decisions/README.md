# Design Decisions

Architecture / design decision records (ADRs) for the
`DevSecNinja/.github` repository. Each ADR documents a single significant
decision: the context that motivated it, the rule itself, and the trade-offs
we accepted.

New decisions are added as `NNNN-short-title.md`, numbered sequentially.
Once accepted, ADRs are immutable — changes are made by adding a new ADR
that supersedes the old one.

## Index

| ADR                                                            | Title                                                                  | Status   |
| -------------------------------------------------------------- | ---------------------------------------------------------------------- | -------- |
| [0001](0001-reusable-workflow-version-inputs.md)               | Reusable workflows must not default package versions                   | Accepted |
| [0002](0002-runtime-ci-hardening.md)                           | Use Harden-Runner for runtime CI hardening                             | Accepted |
| [0003](0003-task-runner-choice.md)                             | Use mise tasks as the task runner                                      | Accepted |
| [0004](0004-automerge-non-major-after-soak.md)                 | Auto-merge all non-major updates after a soak period                   | Accepted |
| [0005](0005-pr-age-cooldown-for-untrusted-timestamps.md)       | PR-age cooldown for registries without a trusted release timestamp     | Accepted |
| [0006](0006-prebuilt-artifact-deploys.md)                      | Deploy prebuilt artifacts instead of passing credentials into builds   | Accepted |
| [0007](0007-mandatory-release-please-app-authentication.md)    | Require GitHub App authentication for Release Please                   | Accepted |
| [0008](0008-pages-custom-domain-registration.md)               | Register Pages domains without managing DNS                            | Accepted |
| [0009](0009-pages-managed-dns-cutover.md)                      | Opt into safe Pages DNS cutover                                        | Accepted |
| [0010](0010-batch-renovate-updates-to-save-actions-minutes.md) | Batch Renovate updates and consolidate CI jobs to save Actions minutes | Accepted |
| [0011](0011-single-automation-github-app.md)                   | One GitHub App for every central automation that opens pull requests   | Accepted |
| [0012](0012-pages-build-github-token.md)                       | Build with the read-only workflow token in the Pages test job          | Accepted |
| [0013](0013-rebase-automerge-branches-when-behind.md)          | Rebase automerge branches when they fall behind                        | Accepted |
| [0014](0014-own-test-report-action.md)                         | Report test results with our own JUnit summary action                  | Accepted |
| [0015](0015-stable-gitleaks-history-fingerprints.md)           | Match gitleaks history alerts on gitleaks' own fingerprint             | Accepted |
| [0016](0016-scoped-pre-commit-tests.md)                        | Scope pre-commit tests to the staged files                             | Accepted |
| [0017](0017-test-public-repos-on-push-to-main.md)              | Test public repositories on every push to main                         | Accepted |
| [0018](0018-shared-lefthook-hooks.md)                          | Share lefthook hooks through a synced file that each repo extends      | Accepted |
| [0019](0019-private-repo-renovate-preset.md)                   | A Renovate preset for private repositories that saves Actions minutes  | Accepted |
| [0020](0020-biome-cli-and-schema-in-lockstep.md)               | Renovate keeps the Biome CLI and its schema on one release             | Accepted |
| [0021](0021-auto-merge-config-sync-prs.md)                     | Auto-merge config-sync pull requests                                   | Accepted |
