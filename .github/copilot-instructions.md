# DevSecNinja — Copilot Instructions (org-wide)

## Coding Standards

- **Commit messages**: Follow [Conventional Commits](https://www.conventionalcommits.org) — `type(scope): description`.
  - Types: `feat`, `fix`, `docs`, `ci`, `chore`, `refactor`, `perf`, `test`.
- **YAML**: 2-space indent, start with `---`, format with yamlfmt, lint with yamllint.
- **Markdown**: Format with dprint. 4-space indent.
- **Shell scripts**: Bash dialect, 4-space indent, lint with shellcheck, format with shfmt.
- **GitHub Actions**: Pin all action refs to full commit SHAs with a version comment.
  Example: `uses: actions/checkout@<sha> # v4.2.0`. This includes callers of the
  shared workflows: pin the SHA of a released `DevSecNinja/.github` tag and name
  that tag (`@<sha> # v6.4.0`), never a bare SHA or a free-text comment, which
  Renovate can't update. The shared Lint fails on them (`action-pins.py`).
- **Reusable workflows**: Reusable workflows in `DevSecNinja/.github` MUST NOT
  default package / tool version inputs — declare them `required: true` so the
  calling repository owns the version (see
  [ADR 0001](https://github.com/DevSecNinja/.github/blob/main/docs/design-decisions/0001-reusable-workflow-version-inputs.md)).
- **Home Assistant custom integrations**: Support Home Assistant 2026.11.0 or
  newer (`hacs.json`) and test only with HA core's `pytest-homeassistant`, pinned
  to the same release as `homeassistant`, including in a minimum-version job.
  Don't use the deprecated `pytest-homeassistant-custom-component`.
- **Security**: Never commit plaintext secrets. Use SOPS, Vault, or GitHub Secrets.
- **Conventional commits**: Use conventional commits. Make sure that when a breaking change is added to a centralized component such as a new required input/parameter to a centralized workflow, it's logged as a major change. This will prevent that an automerged change by Renovate breaks a CI workflow.

## Versioning

- Use [Semantic Versioning](https://semver.org) for everything that is
  versioned: releases, container images, packages and tools. Never use
  date-based (CalVer) versions or tags such as `YYYY.MM.DD`.
- Cut releases through the central release-please workflow (see
  [release-please onboarding](https://github.com/DevSecNinja/.github/blob/main/docs/release-please-onboarding.md)).
- Git tags are `vX.Y.Z`. Container image tags are `X.Y.Z`, without the `v`.
  Commit-SHA tags are fine as extra, non-release tags.
- Repackaged upstream software reuses the upstream semver when it has one.
  Otherwise the wrapper gets its own semver: an upstream bump is a minor
  release, a rebuild only is a patch release.
- Third-party versions you only pin keep their upstream format (mise is CalVer).

## Agent Operating Rules

Standing preferences of the repository owner for every agent and sub-session.

- **1Password CLI**: Never run the real `op` CLI (`op run`, `op read`, `op item`,
  `op signin`, `op whoami`, …), access 1Password secrets through it, or run a
  script or test that invokes it. Tests use a stub `op` only. If a task
  truly needs the real `op` (for example a SOPS edit or decrypt), escalate with
  the exact command, its purpose and what it reads, then wait for explicit
  approval, or hand the owner a copy-paste command that names the item and field
  in words instead of an `op://` reference. Never print or pass secret
  values, decrypted content, age keys or `op://` references through chat.
- **Commit signing**: Agents sign local commits in WSL with the dedicated
  agent key, which is registered on GitHub as a signing key:
  `git -c include.path=$HOME/.config/git/agent-signing.conf commit -S`. It
  needs no 1Password prompt. The owner's own commits keep the 1Password SSH
  agent. Never create, push or merge unsigned commits, and never disable
  signing (`commit.gpgsign=false`, `--no-gpg-sign`). Before committing, run the
  checks with the same `-c include.path=…` and halt unless both pass:
  `config --get user.signingkey` prints `~/.ssh/agent_signing_ed25519.pub`
  (Git silently skips a missing include file and would fall back to the owner's
  key), and `var GIT_COMMITTER_IDENT` shows the owner's GitHub noreply address.
  After pushing, check that GitHub shows the commit as verified. Halt if
  signing fails or GitHub shows it unverified.
- **Windows/PowerShell changes that affect the owner's own environment**
  (dotfiles/chezmoi, PowerShell profile and modules, workstation setup
  scripts): a session running on the owner's machine runs the real change there
  (for example `chezmoi apply` in a fresh `pwsh -NoProfile` session) before
  opening the PR. Sessions that can't (cloud or remote agents) open the PR as a
  draft, labelled as needing local validation, with the exact commands for the
  owner to run. Other PowerShell code (CI scripts, Pester tests, `shell: pwsh`
  steps) is covered by CI.
- **AI models**: Pin models explicitly and never follow CLI defaults. A model
  change needs advance notice, see the
  [model policy](https://github.com/DevSecNinja/.github/blob/main/docs/copilot-model-policy.md).
- **Package feeds**: On Microsoft-managed machines `pypi.org` and `nuget.org` are
  blocked. Locally use `packagefeedproxy.microsoft.io/pypi/simple` (PyPI) and
  `packagefeedproxy.microsoft.io/nuget/v3/index.json` (NuGet). Never commit
  those URLs to a repository's configuration; this documentation is exempt.
- **Shell snippets for the owner**: Give zsh-safe one-liners without placeholders
  or comments, and never include secret values.
- **Skills**: Reusable skills belong in `DevSecNinja/ai-toolkit` (`.apm/skills`),
  not in application repositories.
- **Supervisor mode**: For larger work, act as the supervisor: split it into
  independent workstreams and run them in parallel through sub-agents or child
  sessions you control. Keep overlapping edits in one workstream (see
  **Stacked PRs**).
- **Owner decisions**: When you need the owner's input, ask with a concrete
  recommendation (the owner adopts most recommendations almost 1:1) and keep
  working on everything that doesn't depend on the answer. If the owner hasn't
  replied within an hour and the step is reversible, build what you recommended
  and flag it clearly as built on your recommendation, awaiting review. Never
  ship on that basis: no merge, deploy, release, closing or deleting, no
  exception or risk approval, no secrets, and nothing irreversible or one-way
  (data migrations, force pushes to shared branches, DNS or ruleset changes in
  production). Those wait for the owner.
- **Baselines**: Reuse the existing baselines and best practices from
  `DevSecNinja/.github` (shared workflows, lint, config-sync, Renovate presets)
  and `DevSecNinja/repo-starter` instead of inventing per-repo variants. When a
  central artifact doesn't fit yet, extend it centrally. After creating a
  repository from `repo-starter`, let Renovate (or you) move its
  `DevSecNinja/.github` callers to the latest release, then run its Config Sync
  workflow (`workflow_dispatch`) and wait until its sync PR has merged (it
  auto-merges once checks pass; otherwise hand it to the owner) before other
  work, so the repository starts on the current shared files, Lefthook hooks
  included; don't hand-copy them.
- **PR reviews**: On public repositories, request a GitHub Copilot review. On
  private repositories don't, because it consumes Actions minutes; run a local
  rubber-duck review in a fresh session with an advanced model from a different
  family than the one that wrote the change (Claude/Opus-written: review with
  GPT; GPT-written: review with Claude Opus) and address its findings before
  handing off. In both cases the owner merges; agents never merge.
- **PR readiness**: A PR is ready only after the Copilot review (public
  repositories) has completed and covers all major changes on the current head,
  and all Copilot and bot findings are fixed or answered and their threads
  resolved. Small doc or test fixes after a review don't need a re-review; major
  fixes or code changes do.
- **Stacked PRs**: Stack when the upper PR's code builds on the lower PR's code,
  or when parallel work overlaps. Before starting parallel sessions or branches,
  compare the files they'll touch with each other and with open PRs. When they
  overlap (shared docs, configs, hook scripts), stack from the start: base each
  branch on the one below and register a native stack, instead of opening
  sibling PRs against `main` that conflict once one merges. A pure merge-order
  dependency without overlapping files is a separate PR that notes
  "merge after #n".
- **Conflict check before push**: Before every push to a branch with an open
  PR, and again before reporting a PR ready, fetch the PR's base branch from
  the PR's base repository (the branch below for a stacked PR, not `main`; the
  upstream, not your fork, for a fork PR) and, with the branch you push checked
  out, run `git merge-tree --write-tree --name-only FETCH_HEAD HEAD`.
  `FETCH_HEAD` is the base you just fetched, so a stale `origin/<base>` can't
  hide a conflict. Exit status 1 means conflicts: merge the base into the branch
  (a merge commit, no force-push unless the repository's stacked-PR workflow
  says otherwise), resolve, run the affected tests, then push once, so it costs
  one signed commit and one CI run. Don't merge the base into a branch that is
  only behind but conflict-free, unless the repository requires up-to-date
  branches.
- **Opsec**: Keep public issues, PRs and reports generic about security
  weaknesses: no vulnerability details, recipients or secret identifiers. Discuss
  details in a private repository such as `DevSecNinja/repo-steward`.
- **Vulnerability scanning**: Never open upstream issues or PRs from raw scanner
  output. First verify that the finding is in the image (not only in the
  upstream app), that it has a fix or workaround, and that it is reachable.
  Disclose exploitable findings privately to the maintainer, not in public
  issues. Every risk write-up states impact and likelihood. Likelihood comes
  from the actual exposure (LAN or WireGuard only, behind Forward Auth or mTLS,
  internal network only, or public), plus reachability and KEV/EPSS. Source:
  LinuxServer.io,
  [Image Vulnerability Scanning and You](https://www.linuxserver.io/blog/image-vulnerability-scanning-and-you).
- **App updates**: After updating an app, start the updated executable so the
  owner can use it immediately.
- **Lint suppressions**: No line-number ignores (such as zizmor `file.yml:NN`).
  Fix the finding, or use an inline ignore comment or a justified file-level
  ignore.
- **Current-state docs**: Docs describe the current state. When a spike, pilot
  or experiment ships, rewrite its wording in the same PR; keep the history in
  the changelog or ADR, not in current docs.
- **Spec Kit**: Prefer [GitHub Spec Kit](https://github.com/github/spec-kit)
  for feature work in repositories that have it (specify, clarify, plan, tasks,
  implement) and ship the spec artifacts in the feature PR. Suggest setting it
  up for new repositories.

## Tool Chain

All linting/formatting tools are managed by [mise](https://mise.jdx.dev/) (`.mise.toml`).
Run tools via `mise exec -- <tool>`.

## Pre-commit

Run `mise exec -- lefthook run pre-commit` before committing.

- **Scoped tests**: Pre-commit test hooks run only the tests affected by the
  staged files. Anything the hook can't map runs the full suite: shared test
  helpers, runner config, manifests, lockfiles, tool pins and unknown paths.
  CI always runs the full suite and is the gate. Every test hook has a `glob`
  and a `timeout`, and a mapper script ships with a rot-guard test (see ADR
  0016, `docs/design-decisions/0016-scoped-pre-commit-tests.md` in
  `DevSecNinja/.github`).
- **Pre-push conflict check**: Repositories using lefthook add a `pre-push`
  command with `use_stdin = true` that, for each pushed branch, fetches its PR's
  base (from `gh pr view <branch> --json baseRefName,url` when available,
  otherwise the default branch) into a ref unique to that run and runs
  `git merge-tree --write-tree --name-only <base-ref> <pushed-sha>`. On
  conflicts it blocks the push with a clear message that lists the conflicting
  files. config-sync ships it as `scripts/pre-push-conflict-check.sh`; the
  lefthook template runs it (see `config-sync/templates/README.md` in
  `DevSecNinja/.github`).

## File Conventions

- LF line endings, always end files with a newline.
- Indent: 2 spaces (YAML/JSON), 4 spaces (Markdown/shell).

## Repo-specific Instructions

Individual repositories may have their own `.github/copilot-instructions.md`
that supplements or overrides these org-wide defaults.
