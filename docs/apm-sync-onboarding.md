# APM Sync — onboarding a repo

How to keep a repo's installed [APM (Agent Package Manager)](https://microsoft.github.io/apm/)
primitives — prompts, instructions, agents, skills — up to date with their
upstream packages (e.g. `DevSecNinja/ai-toolkit`).

**The model: Renovate bumps the pin, a post-merge workflow materializes it.**

APM dependencies are pinned to an exact tag in `apm.yml`
(`DevSecNinja/ai-toolkit#v0.1.1`). That gives reproducible installs, but it means
`apm update` can't advance them — it only re-resolves the _same_ exact tag. So we
use the same tool that versions everything else in the org:

1. **Renovate** maintains the `#vX.Y.Z` tag pin in `apm.yml` (via a custom manager
   in [`.renovate/customManagers.json5`](../.renovate/customManagers.json5)).
   It opens a normal `v0.1.1 → v0.2.0` PR that changes **only the manifest text**,
   so it rebases, automerges, and autocloses like any other Renovate PR.
2. Once that bump lands on `main`, the
   [`apm-materialize.yml`](../.github/workflows/apm-materialize.yml) workflow runs
   `apm install` to re-resolve `apm.lock.yaml` and redeploy the primitives, and
   opens a **separate** `chore: materialize APM primitives` PR with the result.

> **Why post-merge, not on the Renovate PR:** pushing the materialized files onto
> Renovate's own branch corrupts Renovate's branch ownership — it stops rebasing
> and automerging the PR and refuses to autoclose it when superseded
> ("branch already modified"). So the materialize step never touches the bump PR;
> it runs after merge and opens its own PR.
>
> (A Renovate `postUpgradeTask` would fold both into one commit, but this org uses
> **Mend-hosted Renovate**, which doesn't run arbitrary postUpgrade commands.)

This is the agentic-primitive counterpart to
[config-sync](../.github/workflows/config-sync.yml): config-sync distributes
static files (linters, editorconfig, renovate), APM distributes installable agent
primitives.

Repos that don't install ai-toolkit still get its org-wide instructions
(`devsecninja-conventions`, `untrusted-repositories`, `writing-style`):
config-sync copies them from this
repository's materialized output. Installing ai-toolkit through APM is only
needed for the rest of its primitives. Config-sync then leaves the
APM-deployed instructions alone; see
[Org-wide AI instructions](architecture.md#org-wide-ai-instructions-ai-toolkit)
for the details, including what to delete before the first `apm install`.

---

## Prerequisites

- The repo already depends on at least one APM package. Install only the
  primitives the repo needs, each pinned by subpath, rather than the whole
  package with its agents, prompts, hooks and MCP servers. Run this once locally
  and commit the result:

  ```sh
  apm install \
    DevSecNinja/ai-toolkit/.apm/instructions/devsecninja-conventions.instructions.md#v0.9.1 \
    DevSecNinja/ai-toolkit/.apm/instructions/untrusted-repositories.instructions.md#v0.9.1 \
    DevSecNinja/ai-toolkit/.apm/instructions/writing-style.instructions.md#v0.9.1 \
    DevSecNinja/ai-toolkit/.apm/skills/renovate-triage-and-merge#v0.9.1 \
    --target copilot
  git add apm.yml apm.lock.yaml .github/ .agents/   # plus any other harness dirs APM wrote
  git commit -m "feat: install ai-toolkit APM primitives"
  ```

  `DevSecNinja/.github`'s own [`apm.yml`](../apm.yml) is the reference: the
  three org-wide instructions (`devsecninja-conventions` relies on
  `untrusted-repositories`, so install them together) and the
  `renovate-triage-and-merge` skill.

  > Pin an explicit `#vX.Y.Z` so Renovate can track it; subpath pins are
  > tracked by their `owner/repo`. `apm_modules/` is the package cache. APM
  > adds it to `.gitignore` on first install; don't commit it.

- The `AUTOMATION_APP_ID` variable + `AUTOMATION_APP_PRIVATE_KEY` secret of the
  shared DevSecNinja Automation App (see [automation-app.md](automation-app.md)).
  The materialize workflow opens its PR with the App token so required CI runs on
  it. Repos onboarded earlier may still hold the same App as
  `RELEASE_PLEASE_APP_ID` / `RELEASE_PLEASE_APP_PRIVATE_KEY`; the reference
  workflow accepts both while they migrate.

- The repo extends the org Renovate presets (so it inherits the apm.yml custom
  manager):

  ```json5
  {
    extends: ["github>DevSecNinja/.github//.renovate/customManagers.json5"],
  }
  ```

  (The `renovate.json5` stub from config-sync extends
  `github>DevSecNinja/.github//.renovate/default.json5`, which includes it.)

---

## Per-repo adoption

Copy the materialize workflow and its scripts (`scripts/apm-materialize/`) into
the consuming repo and pin the action SHAs.
The reference implementation lives in `DevSecNinja/.github` at
[`.github/workflows/apm-materialize.yml`](../.github/workflows/apm-materialize.yml).

It triggers on `push` to `main` (paths: `apm.yml`) plus `workflow_dispatch`, runs
`apm install`, and opens a separate PR via the `open-pr` composite. It is not a
`workflow_call` reusable yet (it opens a PR rather than returning outputs); if a
second consumer adopts it, extract a reusable + config-sync template.

---

## What a run does

1. Triggers **after** an `apm.yml` change lands on `main` (a merged Renovate bump,
   or a manual edit) — or via `workflow_dispatch`.
2. Installs the pinned `apm` CLI (`pip install apm-cli`).
3. Runs `apm install` — re-resolves `apm.lock.yaml` to the new pin and redeploys
   the primitives into the harness directories (`.github/`, `.claude/`, …).
   In `DevSecNinja/.github` it then regenerates the config-sync copies of the
   org-wide ai-toolkit instructions.
4. Opens a separate `chore: materialize APM primitives` PR (App token → CI runs).
   When nothing changed, it's a no-op (no PR).

Net flow per upstream release: **Renovate bump PR** (manifest only, automerges) →
**materialize PR** (lockfile + deployed files, you review and merge). `main` is
briefly ahead on `apm.yml` until the materialize PR merges — harmless for
agent-context files.

---

## Troubleshooting

### The materialize PR opens but no CI runs on it

The PR was opened with `GITHUB_TOKEN` instead of the App. Confirm
`AUTOMATION_APP_ID` (variable) + `AUTOMATION_APP_PRIVATE_KEY` (secret) exist —
in the `production` environment on public repos — and the workflow's App-token
step is wired. The reusable `apm-sync.yml` logs a warning naming the missing
piece when it falls back.

### Renovate isn't opening apm.yml bump PRs

Check the repo extends `.renovate/customManagers.json5` (the apm.yml manager
lives there) and that the dependency is pinned to a `#vX.Y.Z` tag, not an
unpinned ref or a branch.

### `No apm.yml in this repo; nothing to materialize`

The repo hasn't installed any APM package yet. Do the one-time `apm install
<pkg>#vX.Y.Z` in the prerequisites and commit `apm.yml` + `apm.lock.yaml`.

### The materialize PR deletes an installed skill

APM keeps the baseline for updating deployed skill files in a per-user receipt
(`~/.apm/deployment-receipts`), which a fresh runner never has. Without it,
apm 0.35.0 cleans a skill's files as stale and then refuses to redeploy them,
so the materialize PR deletes the whole skill (#713); later versions fail the
install with "no trustworthy local deployment baseline" instead.
`scripts/apm-materialize/install.sh` therefore removes the skill files that
`apm.lock.yaml` records before it runs `apm install`, and apm redeploys them
from the pinned source. An unchanged skill comes back byte for byte. Repos that
copied the scripts need the updated `install.sh`.

### `… is not deployed by DevSecNinja/ai-toolkit at a resolved ref`

`apm install` resolves a new tag pin to a commit through the GitHub commits
API. apm 0.35.0 calls it anonymously first (the runner IP's 60-per-hour limit)
and doesn't retry a rate-limited answer with a token; it still exits 0 but
writes the dependency without `resolved_commit`, and the config-sync refresh
then rejects the lock. `install.sh` therefore fills a missing `resolved_commit`
from an anonymous `git ls-remote` (not under the REST API limit; apm 0.39.3
does the same), and fails when a ref still has no commit.

`install.sh` runs `apm install --no-frozen` when apm offers that flag: from
apm 0.38, `apm install` is `--frozen` by default when `CI` is set, and refuses
the out-of-sync lock this job exists to refresh. Older apm has no such flag and
isn't frozen, so it gets a plain `apm install`.

### Renovate's APM updates fail `renovate/artifacts`

Renovate's apm manager runs `apm install --no-frozen` itself, with the APM
version that `constraints.apm` in `.renovate/base.json5` sets, and
`apm-materialize.yml` pins the same version (`apm_cli_version`). Renovate
updates both in one PR, so the version that writes `apm.lock.yaml` in the
materialize PR is the version that reads it in Renovate's PRs. Without the
constraint, Renovate used the newest APM, which refused the skill files of a
lock written by an older APM ("no trustworthy local deployment baseline"). A
repository whose lock predates APM 1.0 (`lockfile_version: '1'`) and that
deploys a skill needs its lock regenerated once with the pinned APM: move the
skill folders aside, run `apm install`, and commit the lock and the deployed
files (APM 1.0 also deploys the package's `LICENSE` into the skill folder).

---

## Related docs

- [`.github/workflows/apm-materialize.yml`](../.github/workflows/apm-materialize.yml) — the materialize workflow.
- [`.renovate/customManagers.json5`](../.renovate/customManagers.json5) — the apm.yml tag manager.
- [`.github/workflows/config-sync.yml`](../.github/workflows/config-sync.yml) — static-file sync sibling.
- [Release Please onboarding](release-please-onboarding.md) — shares the App auth setup.
- [DevSecNinja Automation App](automation-app.md) — the credential contract.
- [APM consumer docs](https://microsoft.github.io/apm/consumer/) — `install`, `update`, `outdated`.
