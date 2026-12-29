# ADR 0019: A Renovate preset for private repositories that saves Actions minutes

## Status

Accepted. Builds on [ADR 0010](0010-batch-renovate-updates-to-save-actions-minutes.md)
and [ADR 0013](0013-rebase-automerge-branches-when-behind.md). It changes the
alternative "Apply the Renovate settings only to private repositories" that
ADR 0010 rejected: the shared settings stay for every repository, and private
repositories add one opt-in preset on top.

## Context

Private repositories get 2,000 Actions minutes a month on GitHub Free; public
repositories use none (ADR 0010). The shared Renovate defaults are tuned for
public repositories, where an extra CI run costs queue time, not money:

- `rebaseWhen: "auto"` (ADR 0013) resolves to `behind-base-branch` for an
  automerge PR, so every merge to the base branch re-runs CI on every other
  open automerge PR.
- `updateNotScheduled: true` lets Renovate push to open branches at any time,
  not only in the Saturday window.

Measured in eight private repositories that Renovate runs in, from 10 November
to 22 December 2026: 160 workflow runs on `renovate/*` branches, about 1,970
billable minutes. Counting a branch per weekly window (Saturday to Friday) as
one cycle, 80 of those runs (about 990 minutes) were on a head commit after
the first one of its cycle, so they were re-runs after a rebase or an update.
Minutes are estimated per run as `max(jobs, ceil(total_ms / 60000))` from the
Actions timing API. That is an upper bound for this ADR: pushes that bring a
new version into an open branch cost a run either way.

Two facts about private repositories on GitHub Free limit the options:

1. They cannot enforce branch protection or rulesets (the API answers
   `Upgrade to GitHub Pro or make this repository public`), and auto-merge is
   disabled (`allow_auto_merge: false`). A behind-base PR is therefore always
   mergeable, and the merging is done by Renovate itself (`mergedBy` is
   `app/renovate` on the merged Renovate PRs).
2. Renovate's `processBranch` returns `update-not-scheduled` for an existing
   branch outside the schedule when `updateNotScheduled` is `false` (unless a
   rebase was requested). It does so before it looks at automerge, so Renovate
   does not merge that branch outside the window either. In one private
   repository, three of the last five automerge PRs (created in the Saturday
   windows of 5, 12 and 19 December) were merged after the window had closed at
   07:59 Amsterdam time; with `false` each of them would have waited a week.

## Decision

Add `.renovate/private.json5`, an opt-in preset that a private repository
extends **last**, after the default preset, so its values win:

```json5
extends: [
  "github>DevSecNinja/.github//.renovate/default.json5",
  "github>DevSecNinja/.github//.renovate/private.json5",
],
```

It sets:

1. **`rebaseWhen: "conflicted"`.** A branch is rebased (and its CI re-run) only
   when it conflicts, not whenever the base moves. ADR 0013's reasons for
   `auto` do not hold in these repositories: there is no up-to-date
   requirement to stall on, and Renovate can merge a behind-base PR. Rules that
   set their own `rebaseWhen` keep it: docker-gated images (`conflicted`,
   ADR 0005) and the dotfiles devcontainer image (`auto`, branch automerge).
2. **Majors wait for the Dependency Dashboard** (`major.dependencyDashboardApproval:
   true`), so a new major costs no CI until the owner ticks it. Security fixes
   are exempt (`vulnerabilityAlerts.dependencyDashboardApproval: false`).
3. **Open major PRs are updated only in the Saturday window**
   (`major.updateNotScheduled: false`). A manual rebase request still works.

Unchanged: the single weekly window, the weekly `all-non-major` group, monthly
lock-file maintenance (which keeps its own `updateNotScheduled: true`), and
unscheduled, ungrouped security fixes (their `at any time` schedule also keeps
them out of `updateNotScheduled: false`).

`tests/renovate-private-preset.sh` enforces these values and, above all, that
the preset never sets a top-level `updateNotScheduled: false`.

### How a repository opts in, and config-sync

The opt-in is the extra `extends` line above, committed in the repository's own
`renovate.json5`. config-sync bootstraps `renovate.json5` from
`config-sync/templates/renovate.json5` (default preset only), never overwrites
it, and only warns when the top-level `extends` no longer contains the default
preset (`scripts/config-sync/renovate-extends-preset.py`). An added private
entry is therefore left alone. Repositories that still extend the individual
presets (`base.json5`, `packageRules.json5`, …) instead of `default.json5` add
the same line at the end of their list.

## Alternatives considered

- **`updateNotScheduled: false` for every update.** Rejected: it stops
  Renovate from merging its own automerge PRs outside the window, which is the
  common case in these repositories (see Context). Only majors, which are
  merged by hand, use it.
- **`rebaseWhen: "never"`.** Rejected: a conflicting branch would never be
  fixed.
- **Keep `auto` for private repositories.** Rejected: it is the largest source
  of re-runs, and its benefits (up-to-date testing, branch automerge) need
  branch protection that these repositories cannot have.
- **Put the settings in `default.json5`.** Rejected, as in ADR 0010: public
  repositories enforce up-to-date branches and want automerged updates tested
  against the latest base. Renovate config cannot select on repository
  visibility, so private repositories opt in.
- **Add the preset to the stub or to every private repository from
  config-sync.** Deferred: it changes repository-owned files, which is a fleet
  rollout that needs its own decision.

## Consequences

- In private repositories two automerge PRs can merge one after another
  without having been tested together (ADR 0013's first reason). The weekly
  group keeps that to a few small PRs (the group, pins, dprint plugins), and
  ADR 0010 accepted the same trade-off before ADR 0013.
- Lock-file maintenance, a branch automerge, becomes a PR when the base moves
  before it merges; that PR automerges as well, so it costs about one CI run
  either way. The dotfiles devcontainer rule keeps `auto` and is not affected.
- An open major PR is not refreshed during the week. Tick its rebase checkbox
  or add the `rebase` label to update it immediately.
- The saving is at most the roughly 50% measured above, and less in practice.
  A repository that sees little base movement gains little.
