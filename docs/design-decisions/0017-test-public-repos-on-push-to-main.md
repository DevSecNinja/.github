# ADR 0017: Test public repositories on every push to main

## Status

Accepted.

## Context

[`workflow-trigger-conventions.md`](../workflow-trigger-conventions.md) made
`on: pull_request` the only trigger for CI workflows. It reasoned that branch
protection guarantees the merge commit is identical to the last PR head that
passed checks, so a `push: main` run would repeat work already done.

That holds only when branch protection requires branches to be up to date
before merging (strict status checks). A `pull_request` run tests the PR merged
into the base as it was when the run started, so without strict checks two
PRs can each pass against an older `main` and break it together.
[ADR 0013](0013-rebase-automerge-branches-when-behind.md) makes strict checks
the standard for public repositories, with an exception for repositories that
require `pr-cooldown`. In practice the standard is not universal: on
19 December 2026 only three public repositories enforced strict checks in a
ruleset, and `truenas-apps` (the `pr-cooldown` exception), `dotfiles` and this
repository had them off. A merge queue, the other way to test the merge
result, isn't available to repositories owned by a personal account
(ADR 0013).

On 19 December 2026
[DevSecNinja/truenas-apps#1334](https://github.com/DevSecNinja/truenas-apps/pull/1334)
and
[DevSecNinja/truenas-apps#1467](https://github.com/DevSecNinja/truenas-apps/pull/1467)
did exactly that. Its `test.yml` ran only on `pull_request`, so nothing tested
`main` after the merges. Every new PR inherited a red required check it didn't
cause, until
[DevSecNinja/truenas-apps#1528](https://github.com/DevSecNinja/truenas-apps/pull/1528)
fixed `main`.

Public repositories don't use Actions minutes. Private repositories do, and
they share a fixed monthly allowance (ADR 0010).

## Decision

This complements ADR 0013 and doesn't supersede it: strict checks stay the
standard for public repositories. Testing pushes to `main` is the safety net
for the repositories without them.

1. **Test workflows in public repositories also run on
   `push: branches: [main]`**, strict or not. A red run on `main` opens a CI
   failure issue (`ci-failure-issue.yml`) on the merge that broke it. With
   strict checks the run repeats the PR's result, which is free in a public
   repository and keeps one rule for every repository.
2. **Private repositories don't test pushes to `main`.** Their PR runs stay
   the gate.
3. **The workflow decides at run time, not in its triggers.** Test workflows
   declare the `push` trigger and gate every job without `needs:` on
   `github.event_name != 'push' || !github.event.repository.private`. A repo
   that turns private stops paying for push runs, and one that turns public
   starts testing `main`, without a workflow change.
4. **Concurrency cancels PR runs only**
   (`cancel-in-progress: ${{ github.event_name == 'pull_request' }}`), the
   convention for workflows triggered by both PRs and pushes. A running `main`
   run is never cancelled.
5. **No `notify-irm` on test workflows.** The CI failure issue is the signal; a
   broken `main` blocks merges but isn't an outage.

The copy-paste snippet lives in
[`workflow-trigger-conventions.md`](../workflow-trigger-conventions.md#test-workflows-on-push-main-public-repos-only).
This repository's own [`test.yml`](../../.github/workflows/test.yml) follows
it, and `tests/workflow-job-conditions.py` pins its gate.

## Alternatives considered

- **Rely on strict status checks alone.** Rejected: repositories that require
  `pr-cooldown` can't use them (ADR 0013), and the setting can be missing or
  drift without anyone noticing. Lifting the `pr-cooldown` exception is a
  separate decision.
- **Run push tests only in public repositories without strict checks.**
  Rejected: a job-level `if:` can't see the ruleset, so every run would need
  an extra API call to skip a duplicate run that is free anyway.
- **A merge queue.** Not available to repositories owned by a personal account
  (ADR 0013).
- **Test pushes to `main` in private repositories too.** Rejected: it bills a
  run for every merge, Renovate automerges included, to catch a failure the
  next PR run also shows.
- **Leave the `push` trigger out of private repositories' workflows.** Rejected:
  a visibility change would then need a workflow edit, and forgetting it either
  bills minutes or leaves `main` untested.
- **A gate job that checks the visibility once.** Rejected: it would start a
  runner, and bill a minute, on every private push run.

## Consequences

- Public repositories run their tests once more per merge to `main`, Renovate
  automerges included. That costs queue time, not money.
- Private repositories still create a run for every push to `main`. Every job
  in it is skipped, so no runner starts and nothing is billed (verified on a
  private repository: a run whose jobs were all skipped reported 0 billable
  milliseconds). The run concludes `skipped`, which `ci-failure-issue.yml`
  ignores.
- A combined breakage in a private repository still surfaces only on the next
  PR run.
- A `main` failure no longer hides behind an unrelated PR: the failing push
  run points at the merge that caused it.
