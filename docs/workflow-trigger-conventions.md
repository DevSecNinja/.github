# Workflow trigger conventions

Org-wide rules for how GitHub Actions workflows in `DevSecNinja/*` repos
configure their `on:` triggers, `concurrency:` blocks, and Grafana IRM
paging. The aim is to make every Actions run pull its weight — no
duplicate executions, no silent skips, no runaway concurrent runs.

## Why this exists

A small flurry of commits to a PR can fire lint + test on the PR, then
again on `push: main` after merge, and once more on release-please's
response to that same push. Multiply by the set of checks branch
protection requires and the noise drowns out signal — and burns Actions
minutes for nothing.

This doc lays down the rules. They're conservative defaults; deviate
when a workflow genuinely needs more, but document the reason in the
workflow file.

---

## Trigger surface

**Default for CI workflows: `on: pull_request` only**, with one exception:
test workflows in public repos also run on `push: main` (below).

A green PR doesn't always mean a green `main`. A `pull_request` run tests
the PR merged into `main` as it was when the run started. Only strict status
checks ("Require branches to be up to date") make that the commit that lands.
[ADR 0013](design-decisions/0013-rebase-automerge-branches-when-behind.md)
makes them the standard for public repos, but not every repo has them:
repos that require `pr-cooldown` keep them off, and the setting can be missing
or drift. Without them, two PRs can each pass against an older `main` and
still break it together once both land. Merge queues, the other fix, aren't
available to repos owned by a personal account.

### Test workflows on `push: main` (public repos only)

Test workflows in **public** repos also run on `push: branches: [main]`, so a
broken `main` fails on the merge that broke it. That red run on `main` opens a
[CI failure issue](#ci-failure-issues) right away, instead of the breakage
surfacing as an unrelated red check on the next PR. (The issue needs Issues
enabled; `ci-failure-issue.yml` skips repos without them, leaving the red run
on `main` as the only signal.) Public repos don't use Actions minutes, so the
extra run is free; in a repo with strict checks it's a duplicate run that costs
nothing.

**Private repos stay `pull_request`-only**, because every push run would bill
minutes. Gate the push run on the repository's visibility rather than leaving
the trigger out, so a repo that turns private stops paying (and one that turns
public starts testing `main`) without a workflow change:

```yaml
on:
  pull_request:
  push:
    branches:
      - main

permissions:
  contents: read

concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  test:
    # Public repos also test every push to main; private repos skip the push
    # run before a runner starts, so it bills no Actions minutes.
    if: github.event_name != 'push' || !github.event.repository.private
    runs-on: ubuntu-24.04
    timeout-minutes: 10
    steps:
      # Your test steps.
```

- Put the `if:` on **every job without `needs:`**. Jobs that need a skipped job
  are skipped too, unless their `if:` calls a status function such as
  `always()` or `failure()`; repeat the gate on those.
- A skipped job never gets a runner and bills nothing. A private repo's push
  run still appears in the Actions tab, with every job skipped and the run
  concluded `skipped`. `ci-failure-issue.yml` ignores that conclusion, so no
  runner starts there either.
- `pull_request` and `workflow_dispatch` runs are unaffected in every repo.
- Concurrency cancels PR runs only. A running `main` run is never cancelled, so
  a red result can't be wiped out by the next merge. A queued `main` run is
  superseded by a newer push, which tests the same breakage plus the new
  commit.
- Don't skip Renovate's automerge pushes: two automerged updates can break
  `main` together just as two human PRs can.

Lint callers follow the same visibility split for a different reason: pull
requests always lint, and a push to the default branch runs only in public
repos, where results go to code scanning ([below](#lint-callers-by-visibility)).

See [ADR 0017](design-decisions/0017-test-public-repos-on-push-to-main.md).

### Lint callers by visibility

`workflow-templates/lint.yml` is one caller for every repository. It subscribes
to `pull_request` and to `push` on `$default-branch`, and the calling job
decides from `github.event.repository.visibility` before a runner starts:

```yaml
jobs:
  lint:
    # Pull requests always lint; a push runs only in a public repository.
    if: ${{ github.event_name != 'push' || github.event.repository.visibility == 'public' }}
    uses: DevSecNinja/.github/.github/workflows/lint.yml@<sha> # vX.Y.Z
    permissions:
      contents: read
      security-events: write
    with:
      # Public and not a fork PR: upload SARIF and only report failing linters.
      # Otherwise fail the run on a failing linter and add the zizmor gate.
      upload-sarif: ${{ github.event.repository.visibility == 'public' && (github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository) }}
      lint-fail-on-error: ${{ github.event.repository.visibility != 'public' || (github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name != github.repository) }}
      lint-zizmor-blocking: ${{ github.event.repository.visibility != 'public' || (github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name != github.repository) }}
      lint-job-mode: ${{ github.event.repository.visibility == 'public' && 'parallel' || 'single' }}
```

| Repository                       | Pull request | Push to the default branch | Jobs                                              | SARIF                 | Failing linter | zizmor gate |
| -------------------------------- | ------------ | -------------------------- | ------------------------------------------------- | --------------------- | -------------- | ----------- |
| Public                           | lints        | lints                      | one per linter                                    | uploaded              | reported       | off         |
| Public, pull request from a fork | lints        | n/a                        | one per linter, plus the `zizmor gate` job        | off (read-only token) | fails the run  | on          |
| Private, internal or unknown     | lints        | skipped, no runner starts  | one `all linters` job, plus a `zizmor gate` job\* | off                   | fails the run  | on          |

\* In `lint.yml` v6.1.0 the zizmor gate is its own job in both layouts. The
default branch already runs it as a step of the `all linters` job; the next
release carries that.

- **Explicit `public` check.** Test workflows above gate on
  `!github.event.repository.private`, where a missing field counts as public.
  A lint caller uploads results, so it fails closed instead: only the exact
  value `public` gets the push run, the SARIF upload and per-linter jobs. The
  caller sets `lint-job-mode` from the same check, because the reusable
  workflow's `auto` negates `private` too and would run one job per linter when
  the repository metadata is missing.
- **Pull requests always lint.** Only the push run is gated, so a private repo
  never has a skipped PR lint, and its PR run already covers the commit.
- **Fork pull requests are separate from visibility.** GitHub gives them a
  read-only `GITHUB_TOKEN` whatever the workflow requests, so the SARIF upload
  would fail even in a public repo. They keep linting, skip the upload, fail
  the run on a failing linter and get the zizmor gate, so the scan still blocks
  without code scanning.
- **No code scanning, no SARIF.** `lint.yml` only reports a failing linter by
  default (`lint-fail-on-error: false`; the per-linter jobs continue on error
  and the `all linters` summary warns), so the exit codes gate nothing unless
  the caller turns it on. The starter turns `lint-fail-on-error` on exactly
  where `upload-sarif` is off, and leaves the default where results are
  uploaded. gitleaks fails the run either way. The zizmor gate stays an
  independent high-severity, high-confidence check that doesn't depend on
  `lint-fail-on-error`; with that on, zizmor's own step also fails on any
  finding where nothing is uploaded. An internal repo takes this path too; one
  with GitHub Advanced Security edits the expressions to treat `internal` like
  `public`.
- **One gitleaks history upload.** A public push run scans the full history and
  uploads `gitleaks/history`, so the starter is the only uploader in a repo
  that has no other caller. A repo that also has a Secret scan caller sets
  `upload-gitleaks-history: false` in the Lint caller, so each commit gets one
  upload. A private repo has no Lint push run, so its full-history report needs
  that Secret scan caller (see
  [Lint](architecture.md#lint-lintyml)).
- `tests/workflow-job-conditions.py` runs the starter through public, private,
  internal and missing visibility, fork pull requests and other default branch
  names. It checks the inputs the starter decides (`upload-sarif`,
  `lint-fail-on-error`, `lint-zizmor-blocking`, `lint-job-mode`), the jobs that
  run and which of them tolerate a failing linter, against this repository's
  `lint.yml` and the exact release the starter pins.

### Other `push: main` workflows

Keep `push: branches: [main]` in other CI workflows **only** when the workflow
has post-merge-only work to do:

- **Documentation publishing** (e.g. `docs.yml` deploys mkdocs/Pages
  from `main`).
- **release-please** (`release-please.yml` must run on every commit to
  `main` to keep the release PR up to date).
- **Scheduled scans that also want a `main` snapshot** (e.g.
  `image-security.yml` runs weekly and on push to `main` so the latest
  shipped image set is always represented, and the secret-scan caller
  re-scans the full git history with the current gitleaks rules).
- **Lint callers that upload SARIF to code scanning** (public repos). Code
  scanning needs a default-branch analysis: without a `main` run, alerts fixed
  on `main` never close and PR alerts have no baseline.
  `workflow-templates/lint.yml` keeps the push trigger in every repo and gates
  the calling job on visibility, so a private repo skips the push run before a
  runner starts ([below](#lint-callers-by-visibility)).
- **Label / repo config workflows** where the PR run validates and the
  `main` run applies (e.g. `label-sync.yml`).

**Don't use `pull_request_target`.** It runs the base-branch workflow with a
token that can write and with the repository's secrets, even for a PR from a
fork. Checking out or running the PR's code in that workflow hands both to the
PR author, a well-known supply-chain footgun. GitHub also blocks it on public
repositories by default.
zizmor (`dangerous-triggers`) flags every use. Label or greet with
`pull_request` and a same-repository guard
(`github.event.pull_request.head.repo.full_name == github.repository`), or with
`issues` events. A workflow that truly needs it waives the finding inline
(`# zizmor: ignore[dangerous-triggers]`) with the reason next to it, and never
checks out the PR head.

**Don't subscribe to events that can't change the result.** Every job
that starts is billed at least one full minute, and Renovate generates
a lot of incidental events
([ADR 0010](design-decisions/0010-batch-renovate-updates-to-save-actions-minutes.md)):

- Leave `edited` out of `pull_request.types` unless the workflow reads
  the PR title, body, or base branch — Renovate rewrites its PR bodies on
  most runs. Exception: retargeting a PR to another base branch changes
  the merge result but only fires `edited` (no `synchronize`). Keep
  `edited` where a retargeted PR must be re-validated (e.g. stacked PRs),
  and skip title/body-only edits in the workflow instead
  (`github.event.action != 'edited' || github.event.changes.base`), as
  `pages.yml` does.
- Guard `issues: edited` handlers against `renovate[bot]`, which edits
  its Dependency Dashboard issue on nearly every run.
- Skip post-merge work that dependency bumps can't affect with
  `if: github.actor != 'renovate[bot]'` on the calling job. Release
  notes and docs builds are not such work: release-please must run on
  every `main` commit (above), and docs builds filter on their inputs,
  generator and theme dependencies included, rather than on the actor.
- Put such guards on the first job in the `needs:` chain (or on the
  calling job): a skipped job is free, and every job that needs it is
  skipped too — unless that job's `if:` calls a status function such as
  `always()` or `failure()`, which overrides the implicit `success()`
  and lets it run after a skipped need. Repeat the guard on those jobs.

---

## Concurrency

Always set workflow-level concurrency. The right shape depends on
whether mid-run cancellation is safe.

**For PR-only CI (lint / test without a `push` trigger) — cancellable:**

```yaml
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: true
```

This collapses redundant runs when a contributor pushes several commits
in a row. The `pull_request.number || github.ref` fallback keeps groups
distinct between PR runs and any `push` runs of the same workflow.

**For release / docs-publish / release-please — NOT cancellable:**

```yaml
concurrency:
  group: <stable-name>-${{ github.ref }}
  cancel-in-progress: false
```

Mid-run cancellation can corrupt state: half-uploaded release assets,
partially-deployed Pages builds, release-please's own retry-on-empty-PR
logic interrupted mid-write. Let the run finish; queue the next one.

**For workflows triggered by both PRs and pushes (Pages, lint callers that also
run on push, tests in public repos) — cancel PR runs only:**

```yaml
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
```

A newer push to a PR cancels its running run. A running push/main run
is never cancelled, so a production deploy always finishes — but a
_queued_ push/main run is superseded by a later push, because a group
holds at most one pending run. That is intentional: normally only the
newest commit's result (or deploy) matters, and dropping the stale run
saves Actions minutes.

GitHub does not guarantee that runs enter a concurrency group in push
order, so in rare races an older push's run can be the one left
pending, deploying an older commit until the next push. Deploys don't
reconcile against the branch tip; if a deploy looks stale, re-run the
latest workflow run on the branch (or push again).

**Reusable workflows (`on: workflow_call`) generally should not declare
their own concurrency** — the caller owns it. A reusable that sets its
own group can collide with the caller's group across repos and serialize
unrelated runs.

---

## Job timeouts

Every job that runs steps sets `timeout-minutes`. Without one, a hung job
holds its runner for GitHub's default of 360 minutes and bills all of
them. Size it from the job's recent runs: about 3× the p95 duration, at
least 5 minutes. Use 10 when a job has too few runs to measure or
installs a full mise toolchain. Jobs that call a reusable workflow
(`uses:`) can't set it; the called workflow's jobs carry their own.
`tests/workflow-job-timeouts.py` fails when a job in
`.github/workflows/` has none.

A timeout doesn't catch a job whose steps all finished but whose status
GitHub never updated; cancel that run by hand.

---

## Draft PRs

GitHub fires `pull_request` events on draft PRs by default. We do
**not** add `if: github.event.pull_request.draft == false` guards.

release-please opens its release PRs as draft on purpose
(`draft-pull-request: true`) so contributors can spot them mid-cycle
without merging by accident. If we skip CI on drafts, the
required-status-checks list is never satisfied and the release PR can't
merge — defeating the whole flow.

If a particular workflow is genuinely too expensive to run on drafts
(e.g. multi-hour image scans), gate that _job_ on a label
(`if: contains(github.event.pull_request.labels.*.name, 'full-scan')`)
rather than on draft state.

---

## Path filters

We avoid `paths:` / `paths-ignore:` on workflows whose checks are
**required by branch protection**. The interaction is fragile: a
required check that's _skipped_ via path filter blocks merge until you
add a no-op "skipped means success" job — more complexity than the
filter saves.

Path filters are fine on workflows that are **not** required to merge
(scheduled scans, optional previews, advisory jobs).

---

## Notify Grafana IRM

The `notify-irm` job pages the homelab on-call via the composite action
at
[`DevSecNinja/.github/.github/actions/notify-irm`](../.github/actions/notify-irm/).
Conventions:

1. **Gate on `github.ref == 'refs/heads/main'` only.** Do _not_ also
   gate on `github.event_name == 'push'` — that silently skips paging
   on `workflow_dispatch` reruns, which is exactly when an operator is
   most likely to need confirmation that the rerun succeeded or paged.
   See
   [DevSecNinja/dotfiles#265](https://github.com/DevSecNinja/dotfiles/pull/265)
   and
   [DevSecNinja/truenas-apps#317](https://github.com/DevSecNinja/truenas-apps/pull/317).
2. **Don't add `notify-irm` to CI workflows** (lint, test, `ci`). In
   PR-only workflows it's unreachable, and pages on PR-validation are
   low-value: failed PRs can't merge anyway, and the author is already
   looking at the run. A red `push: main` run of a test or lint workflow
   opens a [CI failure issue](#ci-failure-issues) instead; a broken
   `main` blocks merges but isn't an outage worth a page.
3. **Page on workflows that produce real artifacts or modify shared
   state**: deploy, release publish, release-please, docs publish,
   scheduled scans.
4. Always shape the job like:

   ```yaml
   notify-irm:
     needs: [<previous jobs>]
     if: ${{ always() && github.ref == 'refs/heads/main' }}
     uses: DevSecNinja/.github/.github/workflows/notify-irm.yml@<sha> # vX.Y.Z
     with:
       job-failed: ${{ contains(needs.*.result, 'failure') || contains(needs.*.result, 'cancelled') }}
   ```

   `always()` is required so the job runs even when an upstream job
   failed; the explicit `cancelled` check ensures cancellations also
   page (otherwise a stuck deploy that an operator cancels looks like
   a green run from IRM's point of view).

### CI failure issues

Every repo also runs the `ci-failure-issue.yml` caller (see
[`architecture.md`](architecture.md)), which keeps one `ci-failure` issue per
failing default-branch workflow. It doesn't replace `notify-irm`: IRM pages
and auto-resolves for the workflows above, and the issue is the durable record
for every workflow, so both fire on the same failure. Don't add a
`notify-irm` job just to get an issue.

---

## Release flow with release-please

Every release-please caller must authenticate with the shared
DevSecNinja Automation GitHub App (see [`automation-app.md`](automation-app.md)).
The App must be installed with Contents and Pull requests write
permissions and the `AUTOMATION_APP_ID` / `AUTOMATION_APP_PRIVATE_KEY`
credentials must be provisioned. The repository does **not** need
**Allow GitHub Actions to create and approve pull requests** — that
setting governs `GITHUB_TOKEN` only, so leave it off. The reusable
workflow fails closed rather than falling back to `GITHUB_TOKEN`, whose
events do not trigger downstream workflows.

Two publication patterns are supported:

1. **Direct Release Please GitHub Release.** Configure
   `skip-github-release: false` and do not add a competing tag publisher.
   Release Please creates both the `vX.Y.Z` tag and the GitHub Release.
   This is the default for simple consumers.
2. **Split tag publisher.** Configure `skip-github-release: false`,
   `draft: true` and `force-tag-creation: true`, and run the publisher
   on `push: tags: ["v*"]`. Release Please creates a draft release and
   pushes the tag; the publisher adds its assets and notes and
   publishes the draft with `gh release edit --draft=false`. Use this
   only when the publisher must own assets, attestations, container
   images or custom notes. Don't use `skip-github-release: true`: then
   Release Please creates no tag and the publisher never runs.

**Trigger downstream release workflows on `push: tags`, NOT on
`release: created`.** Tag-push events are the stable handoff from
Release Please to a split publisher. See
[DevSecNinja/dotfiles#263](https://github.com/DevSecNinja/dotfiles/pull/263)
and
[DevSecNinja/dotfiles#266](https://github.com/DevSecNinja/dotfiles/pull/266)
for the diagnosis trail.

Pattern B is compatible with **Immutable Releases** because drafts are
mutable: the release locks only when the publisher flips it to
published, after its assets and attestations are ready. Release Please
pushes the tag just before it creates the draft, so the publisher waits
for the draft with a bounded retry before it touches it. Run the
publishing job in a fixed concurrency group with `queue: max`, so a new
run queues instead of cancelling a waiting one. The queue doesn't order
runs by version, so the publisher moves `latest` only when no newer
release already holds it.

`workflow_dispatch` as a manual escape hatch is fine for one-offs
(re-publish a botched release, etc.) but tightens immutability if
removed once the tag-push path is proven.

See
[DevSecNinja/truenas-apps#325](https://github.com/DevSecNinja/truenas-apps/pull/325)
for an end-to-end example caller.

---

## Conventional Commits gate

The `commit-msg` lefthook (where used) verifies messages with
`cog verify`. PRs that squash-merge should ensure the _squash title_
also follows Conventional Commits — that's the line release-please
parses. Use the GitHub merge-queue / "default to PR title" repo setting
to make this automatic.

---

## Quick reference

| Workflow type             | Triggers                                                    | Concurrency    | Notify IRM |
| ------------------------- | ----------------------------------------------------------- | -------------- | ---------- |
| Lint without SARIF upload | `pull_request`                                              | cancel=true    | no         |
| Lint, by visibility       | `pull_request`, `push: main` (job skips push unless public) | cancel=PR only | no         |
| Test                      | `pull_request`, `push: main` (jobs skip push when private)  | cancel=PR only | no         |
| Docs publish              | `push: main`, `pull_request` (preview-only)                 | cancel=PR only | yes        |
| release-please            | `push: main`, `workflow_dispatch`                           | cancel=false   | yes        |
| Release publish           | `push: tags ["v*"]`                                         | cancel=false   | yes        |
| Image security scan       | `schedule`, `workflow_dispatch`, `pull_request`             | cancel=false   | yes        |
| Label sync                | `push: main` (apply), `pull_request` (validate), `schedule` | cancel=false   | optional   |
| Reusable workflow         | `workflow_call`                                             | none (caller)  | n/a        |

---

## Related docs

- [`docs/release-please-onboarding.md`](release-please-onboarding.md) —
  the release flow these conventions assume.
- [`docs/architecture.md`](architecture.md) — fleet architecture
  overview and reusable-workflow catalogue.
