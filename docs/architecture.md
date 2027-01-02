# Architecture & Usage Guide

This document covers the design of `DevSecNinja/.github` and how consuming
repositories use it.

## Repository layout

```text
.
├── .github/
│   ├── workflows/          # Reusable workflow definitions (on: workflow_call)
│   ├── skills/             # Copilot skill definitions
│   ├── CODEOWNERS
│   ├── CONTRIBUTING.md     # Default contributing guide for all repos
│   ├── ISSUE_TEMPLATE/
│   ├── PULL_REQUEST_TEMPLATE.md
│   ├── SECURITY.md
│   └── copilot-instructions.md   # Org-wide Copilot coding standards
├── .renovate/              # Renovate shared preset fragments
├── actions/                # Composite actions (run inside the caller's job)
├── copilot-models.json     # Reviewed model choices (data; explicit consumer opt-in)
├── config-sync/
│   ├── files/              # Files auto-synced to every repo (read-only)
│   │   ├── .github/instructions/     # Org-wide AI instructions, generated from ai-toolkit
│   │   └── .github/labels-base.yaml  # Base label set synced to all repos
│   ├── sync-ai-toolkit-instructions.sh  # Regenerates files/.github/instructions/
│   └── templates/          # Starting-point files — copy & adapt per repo
├── docs/
│   └── design-decisions/   # Architecture Decision Records (ADRs)
├── profile/
│   └── README.md           # Organisation profile shown on github.com/DevSecNinja
├── scripts/                # Scripts the reusable workflows run (one folder per workflow)
├── tests/                  # Contract and script tests (`mise run test`)
└── workflow-templates/     # Starter workflows for the GitHub Actions UI picker
```

---

## Shared Copilot model policy

[`copilot-models.json`](../copilot-models.json) centralizes reviewed, explicit
model choices for opt-in CLI consumers. Consumers fetch this JSON data from
`main`, validate it, log its revision and effective model, and fail closed rather
than use `auto` or a fallback. A personal `.github` repository does not inject
the policy into other repositories automatically. See the
[onboarding and change guide](copilot-model-policy.md) for the contract,
overrides, advance notification, account-specific availability, and rollback.

## Reusable workflows

All reusable workflows live in `.github/workflows/` and are called with
`on: workflow_call`. Pin the `uses:` ref to a full commit SHA with a version
comment and supply the required inputs.

> **Version inputs are always required.** The calling repo owns the tool
> version and annotates it with a `# renovate:` comment so Renovate opens a PR
> (which runs the caller's CI) when a new version is released.
> See [ADR 0001](design-decisions/0001-reusable-workflow-version-inputs.md).

**Workflow scripts.** A `run:` step holds one simple command (#537); longer
logic lives in `scripts/<workflow>/` (for example `scripts/pages/` and
`scripts/label-sync/`), where shellcheck, shfmt and the tests in `tests/` reach
it. A reusable workflow runs in the caller's checkout, so each job that runs a
script first checks `scripts/<workflow>/` out from the DevSecNinja/.github
commit the caller pinned (`job.workflow_sha`) and moves it to `$RUNNER_TEMP`,
where a code checkout doesn't delete it and the caller's linters don't scan it.
`tests/workflow-script-fetch.py` enforces this. Credential preflights that read
the Automation App key are the exception: they stay inline, opted out with
`# lint: allow-inline-script`, because `tests/app-key-confinement.py` pins their
`run:` by hash and allows no earlier step (see
[`automation-app.md`](automation-app.md)). In `config-sync.yml` and
`apm-sync.yml` the script fetch therefore follows the preflight.
`apm-materialize.yml` runs in this repository rather than as a reusable
workflow, so it calls `scripts/apm-materialize/` from its own checkout.

### Lint (`lint.yml`)

Runs up to sixteen linters. By default, linter failures are reported without
failing the workflow; set `lint-fail-on-error` to `true` to make lint failures
fail the workflow. gitleaks is the exception (after v5.3.0): a secret scan that
fails, such as a pull request that adds a secret, gitleaks missing from the
mise config or a gitleaks error, always fails the workflow. In single-job mode the other
failed linters then show as warnings and in the job summary, and a failed setup
step (checkout, mise install) also fails the workflow, since gitleaks couldn't
run. Toggle individual linters on/off with boolean inputs; all
linter toggles default to `true`.

**Job layout (`lint-job-mode`).** Every job is billed at least one full minute,
so one job per linter costs about eight minutes per run even when each linter
takes seconds. `auto` (the default) therefore runs every enabled linter as a
step of a single `all linters` job on **private** repositories, and keeps one
job per linter (`lint / dprint`, `lint / zizmor`, …) on **public** ones, where
minutes are free. Force either layout with `single` or `parallel`. In single-job
mode a failing linter does not stop the others; the last step lists every
failure. Events without a repository payload (such as `schedule`) use the
parallel layout under `auto`. Before switching a repository whose ruleset
requires per-linter checks to `single`, require `all linters` instead — skipped
per-linter jobs report success. See
[ADR 0010](design-decisions/0010-batch-renovate-updates-to-save-actions-minutes.md).

**Linter scripts.** Both layouts run the same scripts from `scripts/lint/` of
this repository, where shellcheck, shfmt and `tests/lint-scripts.sh` reach them.
Because `lint.yml` runs in the caller's checkout, every job first checks those
scripts (and the inline-script checker) out from the DevSecNinja/.github commit
the caller pinned (`job.workflow_sha`), then moves them to `$RUNNER_TEMP`, where
the caller's own linters don't scan them.

**Tool installation.** Every job runs a full `mise install` of the caller's
mise config, never a per-linter subset. The `pipx:` tools (yamllint, checkov)
depend on Python, so when the caller configures one (for example through
`.python-version` and `idiomatic_version_file_enable_tools = ["python"]`), mise
installs that Python first. Callers without a configured Python get no Python
download. Releases up to v2.0.x installed only `uv pipx:<tool>` and fail for
callers that configure Python; v2.1.0+ fixes this.

**Tool cache.** The `all linters` and `gitleaks` jobs cache the installed
tools (`~/.local/share/mise/installs` and `plugins`, not the mise binary) under
a key made of the caller's mise config files, without the mise version (after
v6.0.1). A pull request can't read another pull request's cache, but it can
read the default branch's, so the default-branch runs of these jobs (a push, or
the secret scan's push and schedule runs) save the tools every new pull request
restores instead of installing them again. That keeps a typical single-job
lint run under a minute, so it is billed one minute instead of two. After a
change to the mise config, the previous tools are restored, mise installs only
what changed, and `mise prune --tools` drops the old versions before the new
cache is saved. The other jobs keep mise-action's own cache.

**gitleaks.** gitleaks always runs with `--redact`, and what it scans depends
on the event (v4.1.0+). Before either scan, a canary scan checks that the
effective config (lint-config-dir's `.gitleaks.toml`, `GITLEAKS_CONFIG` or the
repository's `.gitleaks.toml`) still detects a random fake GitHub token. A
config without `[extend] useDefault = true` replaces gitleaks' built-in rules:
with neither rules nor an `[extend]` of its own it detects nothing, so the
step fails and names the fix. Any other config that misses the token, for
example one that extends another rules file or allowlists GitHub tokens, gets
a warning.

- **Pull requests and merge queues** scan only their own commits: those
  reachable from the head but not from the base SHA or the base branch's
  current tip, so base-branch commits merged into the PR are skipped. A secret
  added in the PR fails it, and older history never shows up on an unrelated
  PR. Each finding is annotated on the PR (`::error` with the file, line, rule
  ID and short commit SHA), and the job summary gets a table of rule,
  file:line, commit and author date. Only those fields leave the report, never
  the secret, match or matched line. The same fields plus each finding's
  `.gitleaksignore` fingerprint are uploaded as the
  `gitleaks-findings-<check run ID>` artifact, kept for five days. Under
  `pull_request_target` the PR's commits aren't checked out, so the step fails
  with an explanation instead of scanning.
- **Other events** (push, schedule, dispatch, including dispatch on a PR
  branch) scan the full history, so new gitleaks rules re-check old commits.
  This only reports, with a warning that gives the count. Job logs and
  artifacts of public repositories are public, so there the findings go only to
  code scanning (SARIF, category `gitleaks/history`), whose alerts need write
  access. They're filed as high-severity security alerts (`security-severity
  8.0`, tags `security` and `secret`, level `error`), not quality warnings.
  They're file-level alerts matched across runs on a hash of gitleaks' own
  fingerprint (`commit:file:rule:line`), with the line in the alert message, so editing a
  cited line on the default branch can't re-open a dismissed finding
  ([ADR 0015](design-decisions/0015-stable-gitleaks-history-fingerprints.md)).
  The log shows the count only: gitleaks' own log is withheld, since its
  diagnostics can name findings, and a failed scan prints a generic error. There
  is no file, line, commit, summary or artifact. The SARIF paths are
  percent-encoded and repeated tags removed, so the upload step never logs a path
  or rejects the file, and runs with debug logging skip the upload,
  which then logs the paths it can't fingerprint. Keep `upload-sarif: true` on
  public repositories, or the findings aren't published anywhere. Private
  repositories get the full log, annotations, summary and artifact instead.
  These only warn, unless the caller sets `gitleaks-history-blocking: true`
  (after v5.3.0): then a finding fails the scan. Turn it on in the
  Secret scan caller once existing findings are triaged (rotated, or listed in
  `.gitleaksignore`), so a new one fails the weekly run.
  Internal repositories, whose logs every enterprise member can read, and a
  failed visibility lookup count as public.
  Repositories whose Lint caller runs on pull requests only get the full-history
  scan from a second caller, after each merge, weekly and on dispatch (this
  repository's `secret-scan-caller.yml`). It calls the include mode,
  [`lint-include.yml`](#lint-include-mode-lint-includeyml), with only
  `lint-gitleaks: true`, so linters added to `lint.yml` later never start
  running there. When the Lint caller runs on push too, keep `push` here and
  set `upload-gitleaks-history: false` in the Lint caller (after v5.2.1): the
  Secret scan caller then owns the `gitleaks/history` upload, after each merge,
  weekly and on dispatch, and each commit gets one upload of that category
  instead of two configurations. The Lint push run still scans the history.

```yaml
name: Secret scan
on:
  push:
    branches: ["main"]
  schedule:
    - cron: "23 5 * * 1"
  workflow_dispatch:

permissions:
  contents: read

jobs:
  gitleaks:
    uses: DevSecNinja/.github/.github/workflows/lint-include.yml@<sha> # v4.4.0
    permissions:
      contents: read
      security-events: write
    with:
      # renovate: datasource=github-releases depName=jdx/mise
      mise-version: "2026.10.19"
      # Findings only report; fail the run if the scan or upload fails.
      lint-fail-on-error: true
      # upload-sarif: false # private repos without GitHub Advanced Security
      lint-gitleaks: true
```

**Language linters.** Linters for a programming language run only when the
repository has files of that language: a first step lists them with
`git ls-files` (`scripts/lint/language-files.sh`), and without any it skips the
mise install and the linter, so the job costs seconds. Generated and vendored
paths don't count: the excludes of the shared `dprint.json` (Spec Kit output,
APM-deployed agent files, `node_modules`, `.venv*`).

A language linter also runs only when the repository pins its tool in its mise
config: pinning is the opt-in. Without the pin, the linter is skipped with a
warning that names the fix, and the step passes, so a `lint.yml` bump never
turns a repository's CI red before it has adopted the linter. Once the tool is
pinned, findings fail the linter like any other.

- **ruff** (`lint-ruff`, Python, after v4.5.0) runs `ruff check` and
  `ruff format --diff` on the `*.py` and `*.pyi` files once `ruff` is pinned
  in the repository's mise config. ruff reads the repository's own `ruff.toml`,
  `.ruff.toml` or `[tool.ruff]` in `pyproject.toml`; config-sync's
  [`ruff.toml` template](../config-sync/templates/ruff.toml) is a starting
  point. Findings are annotated on the PR, and with `upload-sarif` they also go
  to code scanning (category `ruff`).
- **Biome** (`lint-biome`, JavaScript, TypeScript, JSON and CSS, after v4.6.0)
  runs `biome ci`, which lints and checks formatting and import order without
  writing, on the `*.js`, `*.mjs`, `*.cjs`, `*.jsx`, `*.ts`, `*.mts`, `*.cts`,
  `*.tsx`, `*.json`, `*.jsonc` and `*.css` files once `biome` 2.4.0 or later is
  pinned in the repository's mise config (an older pin is skipped with a warning,
  like a missing one). Biome reads the repository's own `biome.json` or
  `biome.jsonc`; config-sync's
  [`biome.json` template](../config-sync/templates/biome.json) is a starting
  point. Findings are annotated on the PR, and with `upload-sarif` they also go
  to code scanning (category `biome`). `lint-biome-exclude` skips more paths,
  such as a directory with another root Biome config, which Biome rejects.
  Biome steps aside in repositories that configure ESLint (`eslint.config.*`,
  `.eslintrc*`), which lint in their own CI with their plugins; set
  `lint-biome-with-eslint` to run both. dprint formats only Markdown. Its WASM
  plugins are cached in `~/.cache/dprint` (`actions/cache`, keyed on the dprint
  config), so a run doesn't download and compile them again.
- **PSScriptAnalyzer** (`lint-psscriptanalyzer`, PowerShell, after v4.6.0)
  analyzes the `*.ps1`, `*.psm1` and `*.psd1` files with the runner's `pwsh`.
  It needs no mise: pass `psscriptanalyzer-version` instead, with a Renovate
  annotation (see the [workflow template](../workflow-templates/lint.yml)).
  Without it, a repository with PowerShell files gets a warning that names the
  fix, and the linter skips instead of failing. Once the version is set,
  findings fail as below. That version is installed from the PowerShell
  Gallery unless the runner has it already. The repository's
  `PSScriptAnalyzerSettings.psd1` configures it; config-sync's
  [template](../config-sync/templates/PSScriptAnalyzerSettings.psd1) is a
  starting point. Errors and warnings fail the linter, information findings
  are only annotated. Findings are annotated on the PR, and with `upload-sarif`
  they also go to code scanning (category `psscriptanalyzer`).

**Inline scripts.** Code in a `run:` block is out of reach of linters,
formatters and tests, so a `run:` step may hold exactly one line with one
simple command, such as `./scripts/build.sh`, `bash .github/scripts/x.sh`,
`pwsh -File scripts/x.ps1` or `mise run test`. The `inline scripts` linter
(`scripts/lint-inline-scripts.py`, #537) parses the workflows in
`.github/workflows/` and every composite action (`action.yml` /
`action.yaml`) with a YAML parser, and reports each `run:` step that has more
than one line; a pipe, `&&`, `||`, `;` or `&`; `$(…)`, backticks or `<(…)`; a
heredoc or here-string; `if`/`for`/`while`/`case`; a `${{ }}` expression (pass
it through `env:`, which also prevents template injection); or any code under a
non-bash `shell:` (python, pwsh, cmd, …, including the implicit pwsh of a
Windows `runs-on`). The one exception is a `pwsh` or `powershell` step whose
single line runs one script file: `./tests/x.Tests.ps1`, `& ./scripts/x.ps1`,
`& "$env:GITHUB_ACTION_PATH/x.ps1"` or `pwsh -NoProfile -File scripts/x.ps1`,
optionally with plain arguments. Anything else under PowerShell (a cmdlet,
`;`, a pipe, a variable or `$(…)` argument, a script block, control flow,
redirection, dot-sourcing, `-Command`) is still inline code. Move such code into a script under
`scripts/` or `.github/scripts/` (or the composite action's own directory),
where shellcheck, shfmt and tests reach it. A step that must stay inline opts
out with a comment that gives a reason, directly above the step or inside it
(a YAML comment, or a shell comment in the script; text in strings doesn't
count):

```yaml
# lint: allow-inline-script bootstraps the runner before checkout
- name: Prepare runner
  run: |
    ...
```

Findings are annotated on the file and line of the `run:` key and listed in
the job summary with the opt-outs. They are warnings by default; set
`lint-inline-scripts-blocking: true` to report errors and fail the linter
(a file that can't be parsed then fails it too). This repository's own Lint
runs it blocking. A
later major release makes blocking the default. The checker runs with the
runner's system Python, which ships PyYAML (`ubuntu-24.04`).

The `line endings` linter (`scripts/lint/line-endings.sh`) reports every text
file committed with CRLF or mixed line endings. It reads `git ls-files --eol`,
so git's own `.gitattributes` resolution decides: a path with `-text` (or
`binary`) is stored byte for byte and skipped, and an `eol=crlf` path passes
once git stores it with LF (it only checks it out with CRLF); one still stored
with CRLF is reported like any other. Those rules are
the only way to keep CRLF; the linter has no exclude input. Findings are errors
that fail the linter (and the workflow only with `lint-fail-on-error: true`);
`lint-line-endings-blocking: false` reports them as warnings. To fix them, put
`* text=auto eol=lf` in `.gitattributes` (config-sync bootstraps it, see
[Templates](#templates-config-synctemplates)), run `git add .gitattributes` and
`git add --renormalize .`, and commit both. The linter needs only git.

The `attestations` linter (`scripts/lint/attestations.sh`) verifies the
[artifact attestation](artifact-attestations.md) of every image the repository
pins from its owner's own GHCR namespace (`ghcr.io/<owner>/...`) as the
`image` of a tracked `devcontainer.json` or of a Compose service. It parses the
files with the runner's system Python and PyYAML (JSONC, any YAML layout,
anchors and Compose's `!reset`/`!override` resolved; comments don't count; a
file it can't parse is reported). The job has no registry login, so a private
image is reported as unreadable rather than unattested.
It runs
`gh attestation verify oci://<ref> --owner <owner> --bundle-from-oci`
once per reference (the digest when one is pinned), so it
needs no permission beyond `contents: read`, and it only passes images
attested with `push-to-registry: true`. A reference with a variable is
verified by its literal digest; without one it is reported as unresolved.
Third-party images are out of scope. Findings are warnings by default;
`lint-attestations-blocking: true` reports errors and fails the linter. The
linter needs only git and `gh`, both on the runner.

**Action pins.** The `actionlint` job (and its step in single-job mode) also
runs [`scripts/lint/action-pins.py`](../scripts/lint/action-pins.py), which
fails on a `uses:` value pinned to a commit SHA without a version comment that
Renovate can read, in tracked workflows, `action.yml` files and
`workflow-templates/`. It parses the files as YAML, so `uses:` text inside a
`run:` script doesn't count. Renovate takes the version of a SHA pin from that comment
and skips a pin without one (`unversioned-reference`), so the pin never gets
updated. Pin the SHA of a released tag and name the tag:
`uses: DevSecNinja/.github/.github/workflows/pages.yml@<sha> # v6.4.0`. A pin
that follows a branch, for an action without releases, names only the branch
(`# main`). The check follows Renovate's own line parser, which also means the
comment must follow a space (Renovate misses one after a tab) and the pin must
be on one line in block style (Renovate doesn't read a flow mapping, a quoted
key or a value on the next line). It needs only git and the runner's system
Python, which ships PyYAML. A tracked file it can't read or parse fails it.
zizmor's
`ref-version-mismatch` audit reports the same
pins, plus comments that name the wrong tag, but only as low-severity findings
in code scanning. `lint-actionlint: false` turns the check off with actionlint,
and it fails the workflow only with `lint-fail-on-error: true`, like the other
linters.

**zizmor config.** After v4.7.0, zizmor runs with the shared
[`scripts/lint/zizmor.yml`](../scripts/lint/zizmor.yml), which ships with
`lint.yml` at the commit the caller pinned, unless the repository has its own
`.github/zizmor.yml` or `zizmor.yml` (or `.yaml`). zizmor loads one config only,
so a repository config replaces the shared one and has to repeat its rules. The
shared config disables the `self-repository` audit (zizmor 1.30+), which asks
to rewrite every workspace-relative `uses: ./...` as `uses: $/...`. We pick the
form per workflow instead: `$/` where a reusable workflow must call a sibling at
its own commit (`lint-include.yml` calling `lint.yml`), `./` in callers.

**No line-number ignores.** A repository config may only ignore whole files
under `rules.<audit>.ignore` (`- deploy.yml`, with a comment that gives the
reason). An entry with a line or line:column suffix (`lint.yml:21`,
`lint.yml:21:7`) goes stale as soon as the workflow changes, then silences the
wrong line or nothing, so `zizmor.sh` fails the step on it
([`zizmor-config.py`](../scripts/lint/zizmor-config.py)) after zizmor has run.
Waive a single finding with an inline `# zizmor: ignore[<audit>]` comment
instead: it moves with the code.

**zizmor persona and gate.** zizmor runs with the pedantic persona, which also
reports workflow-level write permissions (`excessive-permissions`) that the
regular persona skips. The shared config turns off pedantic's three noise-only
audits: `undocumented-permissions`, `anonymous-definition` and
`concurrency-limits`. In SARIF mode zizmor never fails the step. A public
repository blocks on its alerts only once code scanning merge protection (a
ruleset rule for the zizmor tool) is set up for its default branch. Without code
scanning (private repositories on GitHub
Free), `lint-zizmor-blocking: true` adds a zizmor gate that fails the
workflow on high-severity, high-confidence findings, whatever
`lint-fail-on-error` says: a `zizmor gate` job in both layouts (v6.1.0 and
earlier), and a blocking step of the `all linters` job in single-job mode in
later releases, which saves a second billed job and mise install per run.
Waive a finding with an inline
`# zizmor: ignore[<audit>]` comment that gives the reason; repo-steward lists
every ignore.

| Input                          | Description                                                            |
| ------------------------------ | ---------------------------------------------------------------------- |
| `mise-version`                 | **Required.** mise version to install.                                 |
| `golangci-lint-version`        | **Required.** golangci-lint version to install.                        |
| `go-version-file`              | Go version file for setup-go. Default: `go.mod`.                       |
| `psscriptanalyzer-version`     | PSScriptAnalyzer version; skips with a warning if unset. After v4.6.0. |
| `lint-config-dir`              | Optional linter config directory. Default: `""`.                       |
| `lint-fail-on-error`           | Fail when a linter fails (gitleaks always does). Default: `false`.     |
| `lint-job-mode`                | `auto`, `single`, or `parallel` (see above). Default: `auto`. v3.3.0+. |
| `upload-sarif`                 | Upload SARIF (checkov, trivy, zizmor, language linters). Default: on.  |
| `upload-gitleaks-history`      | Upload the gitleaks history (see above). Default: on. After v5.2.1.    |
| `gitleaks-history-blocking`    | Fail on private history findings (see above). Default: off. v5.3.0+.   |
| `lint-dprint`                  | Markdown formatting (dprint). Default: `true`.                         |
| `lint-dprint-exclude`          | More dprint excludes, one glob per line. Default: `""`. v6.0.0+.       |
| `lint-yamlfmt`                 | YAML formatting (yamlfmt). Default: `true`.                            |
| `lint-yamlfmt-exclude`         | Path globs yamlfmt skips, one per line. Default: `""`. v6.0.0+.        |
| `lint-yamllint`                | YAML linting (yamllint). Default: `true`.                              |
| `lint-yamllint-exclude`        | Path globs yamllint skips, one per line. Default: `""`. v6.0.0+.       |
| `lint-actionlint`              | GitHub Actions linting and action pins (see above). Default: `true`.   |
| `lint-gitleaks`                | Secret scanning (gitleaks). Default: `true`.                           |
| `lint-go`                      | Go linting (golangci-lint). Default: `true`.                           |
| `lint-shellcheck`              | Shell linting (shellcheck). Default: `true`.                           |
| `lint-shellcheck-exclude`      | Path glob shellcheck skips (`*` also matches `/`). Default: `""`.      |
| `lint-shfmt`                   | Shell formatting (shfmt). Default: `true`.                             |
| `lint-shfmt-exclude`           | Path glob shfmt skips (`*` also matches `/`). Default: `""`.           |
| `lint-checkov`                 | IaC security scan (checkov). Default: `true`.                          |
| `lint-trivy`                   | Filesystem scan (trivy). Default: `true`.                              |
| `lint-zizmor`                  | Actions security scan (zizmor). Default: `true`.                       |
| `lint-zizmor-blocking`         | Fail on high zizmor findings (see above). Default: `false`.            |
| `lint-ruff`                    | Python linting (ruff, see above). Default: `true`. After v4.5.0.       |
| `lint-biome`                   | JS/TS/JSON/CSS linting (Biome). Default: `true`. After v4.6.0.         |
| `lint-biome-exclude`           | Bash pattern of paths Biome skips. Default: `""`. After v4.6.0.        |
| `lint-biome-with-eslint`       | Run Biome next to ESLint. Default: `false`. After v4.6.0.              |
| `lint-psscriptanalyzer`        | PowerShell linting (PSScriptAnalyzer). Default: `true`. After v4.6.0.  |
| `lint-config-drift`            | Config-drift check. Default: `false`.                                  |
| `lint-inline-scripts`          | Inline-script check (see above). Default: `true`. After v4.4.0.        |
| `lint-inline-scripts-blocking` | Report inline scripts as errors. Default: `false`. After v4.4.0.       |
| `lint-line-endings`            | CRLF line-endings check (see above). Default: `true`. After v4.7.0.    |
| `lint-line-endings-blocking`   | Report CRLF as errors and fail. Default: `true`. After v4.7.0.         |
| `lint-attestations`            | GHCR image attestations (see above). Default: `true`. After v5.0.1.    |
| `lint-attestations-blocking`   | Report unattested images as errors. Default: `false`. After v5.0.1.    |

**Example caller:** `workflow-templates/lint.yml` is the starter. One caller
serves every repository: it lints every pull request, runs on push to the
default branch only in public repositories, and picks the SARIF upload, whether
a failing linter fails the run, the zizmor gate and the job layout from
`github.event.repository.visibility` (see
[Lint callers by visibility](workflow-trigger-conventions.md#lint-callers-by-visibility)).
Its shape:

```yaml
on:
  pull_request:
  # Code scanning needs a default-branch baseline, and only public
  # repositories upload SARIF; the lint job skips the push run elsewhere.
  push:
    branches: ["main"]

# A newer push to a PR cancels its running run. A running push/main run is
# never cancelled, but a queued one is superseded by a newer push (only the
# latest commit's result matters, and it saves minutes).
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  lint:
    # Pull requests always lint; a push runs only in a public repository.
    if: ${{ github.event_name != 'push' || github.event.repository.visibility == 'public' }}
    uses: DevSecNinja/.github/.github/workflows/lint.yml@<sha> # v6.1.0
    permissions:
      contents: read
      security-events: write
    with:
      # renovate: datasource=github-releases depName=jdx/mise
      mise-version: "2026.4.5"
      # renovate: datasource=github-releases depName=golangci/golangci-lint
      golangci-lint-version: "v2.11.4"
      # lint-config-dir: config-sync/files
      # Public and not a fork PR (read-only token): upload SARIF and only
      # report failing linters. Otherwise fail the run on a failing linter and
      # add the zizmor gate. A private repo gets one `all linters` job; a public
      # fork PR keeps one job per linter, and the pinned release runs the gate
      # as its own job.
      upload-sarif: ${{ github.event.repository.visibility == 'public' && (github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository) }}
      lint-fail-on-error: ${{ github.event.repository.visibility != 'public' || (github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name != github.repository) }}
      lint-zizmor-blocking: ${{ github.event.repository.visibility != 'public' || (github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name != github.repository) }}
      lint-job-mode: ${{ github.event.repository.visibility == 'public' && 'parallel' || 'single' }}
```

The starter keeps the gitleaks history report on public pushes and is its only
uploader. A repository that also has the Secret scan caller above sets
`upload-gitleaks-history: false` in the Lint caller; a private repository has no
Lint push run, so it gets its full-history report from that Secret scan caller.

### Lint, include mode (`lint-include.yml`)

`lint.yml` is the exclude mode: every linter runs unless the caller sets
`lint-<name>: false`. `lint-include.yml` (v4.4.0+) is the include mode: every
linter is off unless the caller sets `lint-<name>: true`, and linters added to
`lint.yml` later stay off until a caller enables them. Use it when a caller
wants a few specific linters, such as the secret-scan caller above, instead of
keeping a list of linters to turn off.

It takes the same inputs as `lint.yml` with the same defaults, except that
every `lint-<name>` linter defaults to `false`, and passes them all to the
`lint.yml` of the same commit (through GitHub's `$/` self-repository syntax),
so linters behave exactly as described above. Grant the calling job
`contents: read` and `security-events: write`. `tests/lint-include.py` fails CI
when `lint.yml` gains an input that `lint-include.yml` doesn't forward.

### Auto-fix formatting (`autofix.yml`)

Runs dprint, yamlfmt, and shfmt in write mode, then commits and pushes any
formatting changes.

| Input                | Description                                            |
| -------------------- | ------------------------------------------------------ |
| `mise-version`       | **Required.** mise version to install.                 |
| `autofix-config-dir` | Optional formatter config directory. Default: `""`.    |
| `autofix-dprint`     | Markdown formatting (dprint). Default: `true`.         |
| `autofix-yamlfmt`    | YAML formatting (yamlfmt). Default: `true`.            |
| `autofix-shfmt`      | Shell formatting (shfmt). Default: `true`.             |
| `commit-message`     | Commit message. Default: `style: auto-fix formatting`. |

### Release (`release.yml`)

Creates a GitHub Release from a version tag using `git-cliff` for release
notes.

| Input          | Description                            |
| -------------- | -------------------------------------- |
| `mise-version` | **Required.** mise version to install. |
| `tag`          | **Required.** Tag name, e.g. `v1.2.3`. |

**Example caller:**

```yaml
on:
  push:
    tags: ["v*"]

jobs:
  release:
    uses: DevSecNinja/.github/.github/workflows/release.yml@<sha> # v1.0.0
    permissions:
      contents: write
    with:
      # renovate: datasource=github-releases depName=jdx/mise
      mise-version: "2026.4.5"
      tag: ${{ github.ref_name }}
```

### Release Please (`release-please.yml`)

Opens or updates release PRs and creates version tags from Conventional
Commits. GitHub App authentication is mandatory so release PR and tag
events trigger downstream workflows; the reusable fails closed for
missing, empty or whitespace-only credentials and never uses
`GITHUB_TOKEN`. It authenticates as the shared DevSecNinja Automation
App — see [`automation-app.md`](automation-app.md).

| Input / secret               | Description                                                                         |
| ---------------------------- | ----------------------------------------------------------------------------------- |
| `AUTOMATION_APP_PRIVATE_KEY` | Secret. App private key; pass it by name (v3.4.0+). The App ID is read from `vars`. |
| `app-id`                     | Explicit App ID; overrides the `AUTOMATION_APP_ID` variable. Default: empty.        |
| `app-private-key`            | Secret. Explicit private key; overrides `AUTOMATION_APP_PRIVATE_KEY`.               |
| `app-environment`            | Environment holding the credentials. Default: `production`.                         |
| `target-branch`              | Branch to track. Default: `main`.                                                   |
| `config-file`                | Release Please configuration path.                                                  |
| `manifest-file`              | Release Please manifest path.                                                       |

The App installation needs only Contents and Pull requests write
permissions (Metadata read is automatic). The repository does not need
**Allow GitHub Actions to create and approve pull requests**.

Callers choose one publication pattern:

1. Set `skip-github-release: false` for a direct Release Please GitHub
   Release, with no competing tag publisher. This is the default for
   simple consumers.
2. Set `skip-github-release: false`, `draft: true` and
   `force-tag-creation: true` with a tag-triggered publisher that owns
   assets, attestations and notes. Release Please creates a draft
   release and pushes the tag; the publisher publishes the draft. Use it
   only when those custom publication steps are needed. Don't set
   `skip-github-release: true`: Release Please then creates no tag.

See the [onboarding guide](release-please-onboarding.md),
[ADR 0007](design-decisions/0007-mandatory-release-please-app-authentication.md)
and [ADR 0011](design-decisions/0011-single-automation-github-app.md).

### Pages (`pages.yml`)

Runs configurable site validation commands, deploys the production artifact to
GitHub Pages and/or Cloudflare Pages from the configured production branch, and
optionally deploys same-repository pull request previews to Cloudflare Pages.
Cloudflare jobs detect missing Cloudflare secrets before any deploy work. Missing
secrets fail production Cloudflare deploys and skip preview-only deploys.
An optional production custom domain can be registered after deployment. Callers
may also opt into safe DNS CNAME creation; DNS remains unmanaged by default.

| Input                              | Description                                                                                      |
| ---------------------------------- | ------------------------------------------------------------------------------------------------ |
| `node-version`                     | **Required.** Node.js version to install.                                                        |
| `node-cache`                       | Package manager cache for test and production jobs. Default: empty (disabled).                   |
| `go-version`                       | Go version to install before the build. Required for Hugo Modules. Default: empty (no Go setup). |
| `go-version-file`                  | File to read the Go version from, used only when `go-version` is empty.                          |
| `wrangler-version`                 | **Required.** Wrangler version to install for previews; inputs cannot be conditional.            |
| `production-branch`                | Branch that deploys to production. Default: `main`.                                              |
| `artifact-path`                    | Directory uploaded to Pages. Default: `.`.                                                       |
| `artifact-name`                    | Deploy a prebuilt artifact from an earlier caller job instead of building. Default: empty.       |
| `install-command`                  | Dependency install command. Default: `npm ci`.                                                   |
| `test-command`                     | Validation command block. Default: empty.                                                        |
| `test-setup-command`               | Optional command after install and before tests.                                                 |
| `test-report-paths`                | JUnit XML that `test-command` writes; shows it on the run page (`actions/test-report`). Off.     |
| `test-report-title`                | Heading of that test results summary. Default: `Tests`.                                          |
| `build-command`                    | Optional build command before deployment.                                                        |
| `build-github-token`               | Run `build-command` in the read-only test job with `GITHUB_TOKEN`. Default: `false`.             |
| `build-artifact-name`              | Artifact name used by `build-github-token`; unique per call. Default: `pages-build`.             |
| `pre-deploy-command`               | Optional production-only pre-upload command.                                                     |
| `pre-preview-command`              | Optional preview-only pre-deploy command.                                                        |
| `update-sitemap-lastmod`           | Update sitemap `<lastmod>` dates. Default: `false`.                                              |
| `sitemap-path`                     | Sitemap file path. Default: `sitemap.xml`.                                                       |
| `github-pages`                     | Deploy production to GitHub Pages. Default: `true`.                                              |
| `cloudflare-preview`               | Enable Cloudflare pull request previews. Default: `true`.                                        |
| `cloudflare-production`            | Deploy production to Cloudflare Pages. Default: `false`.                                         |
| `cloudflare-production-on-release` | Deploy Cloudflare production only on `release` events, not every main commit. Default: `false`.  |
| `cloudflare-custom-domain`         | Register one lowercase FQDN after a production deploy. Default: empty.                           |
| `cloudflare-manage-dns`            | Create the custom-domain CNAME when absent; never replace conflicts. Default: `false`.           |
| `cloudflare-dns-zone`              | Lowercase zone apex containing the custom domain. Required when DNS management is enabled.       |
| `cloudflare-dns-proxied`           | Proxy a workflow-created CNAME through Cloudflare. Default: `true`.                              |
| `cloudflare-acceptance`            | Deploy an acceptance build to Cloudflare on main commits. Default: `false`.                      |
| `cloudflare-acceptance-branch`     | Cloudflare branch name for acceptance deploys. Default: `acceptance`.                            |
| `cloudflare-project-name`          | Cloudflare Pages project; lowercase letters, numbers, and hyphens only.                          |
| `cloudflare-production-branch`     | Cloudflare production branch. Default: `main`.                                                   |
| `preview-comment-marker`           | Marker used to update the preview PR comment.                                                    |

**Test results on the run page.** Set `test-report-paths` to the JUnit XML that
`test-command` writes (for example vitest
`--reporter=default --reporter=junit --outputFile.junit=test-results.xml`).
After the tests, passed or failed, the test job runs
[`actions/test-report`](../actions/test-report/README.md) from the same
`DevSecNinja/.github` commit as the workflow, so it needs no separate pin and no
permissions. `test-report-paths` requires `test-command`.

Build, pre-deploy, and pre-preview commands run with an `APP_COMMIT_SHA`
environment variable set to `${{ github.event.pull_request.head.sha || github.sha }}`.
On `pull_request` events `github.sha` is the ephemeral merge commit, so builds
should read `APP_COMMIT_SHA` to stamp the real PR head commit in previews.

**Runs that cost nothing.** Every job is billed at least one minute, so the
workflow skips whole runs that cannot change anything (v3.3.0+; see
[ADR 0010](design-decisions/0010-batch-renovate-updates-to-save-actions-minutes.md)):

- `pull_request: edited` events are skipped unless the base branch changed —
  title and body edits (Renovate rewrites its PR bodies on most runs) never
  change the site. New callers should not subscribe to `edited` at all.
- `closed` events are skipped when there is no preview to clean up:
  Renovate/Dependabot PRs, fork PRs, or `cloudflare-preview: false`.
- Renovate/Dependabot PRs (matched on PR author as well as actor) run the
  tests but never the Cloudflare detection step or a
  preview deploy, even when a human
  updates the branch.

Production deploys on push, release, and `workflow_dispatch` are never
skipped, whoever triggered them.

#### Deploying a prebuilt artifact

This workflow provides a fixed build environment: Node, Go, an install command
and a build command. A build that needs anything else — a `GITHUB_TOKEN` to
read the API, a cloud credential, a toolchain that isn't here — should not try
to smuggle it through more inputs. Build it in your own job and hand over the
result:

```yaml
jobs:
  build:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      issues: read          # whatever *your* build needs
    steps:
      - uses: actions/checkout@<sha>
      - uses: actions/setup-node@<sha>
        with:
          node-version: "24"
      - run: npm ci && npm test && npm run build
        env:
          GITHUB_TOKEN: ${{ github.token }}
      - uses: actions/upload-artifact@<sha>
        with:
          name: site
          path: dist
          # v4+ omits dotfiles; needed for .well-known, .nojekyll, …
          include-hidden-files: true

  pages:
    needs: build
    uses: DevSecNinja/.github/.github/workflows/pages.yml@<sha> # vX.Y.Z
    permissions:
      contents: read
      deployments: write
      id-token: write
      pages: write
    with:
      artifact-name: site
      artifact-path: dist
      cloudflare-project-name: my-site
```

A repository may call this workflow more than once — once per site. Cloudflare
deploy and preview concurrency is scoped per project name, so parallel calls do
not cancel or serialise each other. Give each call its own
`preview-comment-marker` so the preview comments don't overwrite one another.

`artifact-name` and `build-command` are mutually exclusive — the artifact is
deployed exactly as uploaded. With `artifact-name` set the deploy jobs skip
Node/Go setup, install and build entirely.

For builds that only need `GITHUB_TOKEN` (for example to avoid GitHub API rate
limits), set `build-github-token: true` with `build-command` instead. The
command runs once in the `contents: read` test job with the token exported, and
the deploy jobs download the result; no deploy job sees the token. See
[ADR 0012](design-decisions/0012-pages-build-github-token.md).

#### Cloudflare custom-domain migration

Set `cloudflare-custom-domain` only with `cloudflare-production: true`, an
explicit `cloudflare-project-name`, the required Wrangler version, and
`CLOUDFLARE_ACCOUNT_ID` / `CLOUDFLARE_API_TOKEN` secrets. Registration needs
Account Cloudflare Pages Write permission. The workflow validates the domain as
a lowercase FQDN, deploys production, then reads or creates that domain through
the official Pages API. Preview, acceptance, pull request cleanup, and GitHub
Pages deploys never register it.

The registration job reports three reusable-workflow outputs:
`cloudflare-custom-domain-status` and
`cloudflare-custom-domain-dns-target`, plus
`cloudflare-custom-domain-dns-action` (`unmanaged`, `created`, or `no-op`). The
DNS target comes from the Pages project API's `subdomain` field, not from the
requested project name. Cloudflare can assign a collision-safe value such as
`net-worth-calculator-xn8.pages.dev`, even when
`cloudflare-project-name` is `net-worth-calculator`.

Wrangler remains responsible for Pages project creation and deployment. It does
not provide robust generic DNS-record lifecycle management, so the optional
cutover uses Cloudflare's official REST API with the same token. To enable it,
set `cloudflare-manage-dns: true`, provide the containing zone apex through
`cloudflare-dns-zone`, and optionally set `cloudflare-dns-proxied` (default
`true`). The token then needs Account Cloudflare Pages Write, Zone Read, and DNS
Edit permissions.

The workflow resolves exactly one active zone in the configured account, reads
all exact-name records, and creates a TTL-auto CNAME only when no record exists.
An exact CNAME to the resolved target with the requested proxy state is a no-op.
Any other type, target, proxy state, duplicate, or ambiguous zone fails without
modification. It never replaces or deletes a record.

For a workflow-managed cutover:

1. Deploy and verify the generated `pages.dev` site.
2. Set `cloudflare-custom-domain`, `cloudflare-manage-dns: true`, and
   `cloudflare-dns-zone`. The custom domain must equal the zone or be its
   subdomain.
3. Review the summary for the resolved project, CNAME target, DNS action, proxy
   state, and Pages domain status. A bounded activation wait may end in
   `initializing` or `pending` while Cloudflare finishes propagation; failed or
   unexpected states fail the job.
4. Keep the previous host or DNS value available as a rollback path until the
   custom domain and certificate are stable. Disabling DNS management does not
   delete records. To roll back a newly created record, restore the prior service
   first if applicable, then explicitly remove the CNAME in Cloudflare.

Leave `cloudflare-manage-dns` at its default `false` for manual or externally
managed DNS. Registration retains the v3.1 behavior and reports the target
without calling the DNS API.

Because artifacts are scoped to the workflow run and a reusable workflow's jobs
run inside the caller's run, no extra permissions and no credential handoff are
involved. Note that the same artifact is deployed to previews and to
production; if previews must be built without credentials, branch on
`github.event_name` in your own build job. See
[ADR 0006](design-decisions/0006-prebuilt-artifact-deploys.md).

**Example caller:**

```yaml
on:
  push:
    branches: ["main"]
  pull_request:
    # No `edited`: title/body edits never change the site.
    types: [opened, synchronize, reopened, closed]
  workflow_dispatch:

# A newer push to a PR cancels its running run. A running push/main run is
# never cancelled, but a queued one is superseded by a newer push (only the
# latest commit is worth deploying, and it saves minutes).
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  pages:
    uses: DevSecNinja/.github/.github/workflows/pages.yml@<sha> # v3.3.0
    permissions:
      contents: read
      deployments: write
      id-token: write
      issues: write
      pages: write
      pull-requests: write
    with:
      # renovate: datasource=node-version depName=node
      node-version: "24"
      # renovate: datasource=npm depName=wrangler
      wrangler-version: "3"
      # Required when the site resolves a theme through Hugo Modules, which
      # shells out to Go. Without it the runner's preinstalled Go is used.
      # renovate: datasource=golang-version depName=go
      go-version: "1.26.5"
      test-setup-command: npx playwright install webkit --with-deps
      test-command: |
        npm run test:unit
        npm run test:html
        npm run test:a11y
        npm run test:e2e
      update-sitemap-lastmod: true
      # Optional Cloudflare production instead of GitHub Pages:
      # github-pages: false
      # cloudflare-production: true
      # cloudflare-project-name: "my-site"
      # cloudflare-custom-domain: "www.example.com"
      # cloudflare-manage-dns: true
      # cloudflare-dns-zone: "example.com"
      # cloudflare-dns-proxied: true
    secrets:
      CLOUDFLARE_ACCOUNT_ID: ${{ secrets.CLOUDFLARE_ACCOUNT_ID }}
      CLOUDFLARE_API_TOKEN: ${{ secrets.CLOUDFLARE_API_TOKEN }}
```

### Config Sync (`config-sync.yml`)

Syncs files from `config-sync/files/` to the calling repository. Runs on a
weekly schedule and opens a PR when files drift.

**Source layout mirrors target layout.** A file at
`config-sync/files/<path>` is synced to `<repo>/<path>`, recursively. For
example, `config-sync/files/.github/CODEOWNERS` lands at
`<repo>/.github/CODEOWNERS`.

**Per-repo opt-out.** List paths (one per line, repo-relative) in
`.github/.config-sync-ignore` to skip them during sync. `#` comments and
blank lines are allowed. The `unmanaged` repo topic remains the
all-or-nothing escape hatch.

**The sync PR auto-merges.** The job arms GitHub auto-merge (squash) on the PR
it opens or updates, so it merges once the default branch's required status
checks pass. A branch without required status checks (a ruleset or classic
branch protection) only gets a notice, and the PR waits for a manual merge.
`auto-merge: false` turns it off and disarms the sync PR on its next update
([ADR 0021](design-decisions/0021-auto-merge-config-sync-prs.md)).

**APM-managed paths are skipped.** When the calling repo has an
`apm.lock.yaml`, every path listed there under `deployed_files` is left
alone. So is every generated file whose provenance marker names a package
the repo installs whole through APM, even when the repo's pinned release
doesn't ship that file yet, and every file generated from the calling repo
itself. A subpath pin (`owner/repo/<path>#vX.Y.Z`) only owns the files it
deploys. A repo that installs `DevSecNinja/ai-toolkit` through APM keeps its
own pinned copy of the org-wide AI instructions instead of getting a second
one. See [Org-wide AI instructions](#org-wide-ai-instructions-ai-toolkit).

| Input / secret               | Description                                                                         |
| ---------------------------- | ----------------------------------------------------------------------------------- |
| `sync-templates`             | Also bootstrap the other `config-sync/templates/` files. Default: `false`.          |
| `central-ref`                | Git ref of `DevSecNinja/.github` to sync from. Default: `main`.                     |
| `AUTOMATION_APP_PRIVATE_KEY` | Secret. App private key; pass it by name (v3.4.0+). The App ID is read from `vars`. |
| `app-id`                     | Explicit App ID; overrides the `AUTOMATION_APP_ID` variable. Default: empty.        |
| `app-private-key`            | Secret. Explicit private key; overrides `AUTOMATION_APP_PRIVATE_KEY`.               |
| `app-environment`            | Environment holding the credentials. Default: `production`.                         |
| `auto-merge`                 | Arm GitHub auto-merge (squash) on the sync PR. Default: `true`.                     |

**Authentication (v3.4.0+).** The sync PR is opened as the shared
DevSecNinja Automation GitHub App (see [`automation-app.md`](automation-app.md)),
so it runs the repository's CI and needs no _Allow GitHub Actions to create
and approve pull requests_ setting. Without App credentials the workflow
falls back to `GITHUB_TOKEN` with a warning naming what is missing; that PR
only opens when the setting is enabled, and it runs no CI.

The calling job grants `contents: write` and `pull-requests: write` (used by
the fallback). `issues: write` is no longer needed: the `config-sync` label is
created with the Pull requests permission. A caller that grants less than the
job requests fails with `startup_failure` before any step runs.

**Example caller:**

```yaml
jobs:
  sync:
    uses: DevSecNinja/.github/.github/workflows/config-sync.yml@<sha> # v3.4.0
    permissions:
      contents: write
      pull-requests: write
    secrets:
      AUTOMATION_APP_PRIVATE_KEY: ${{ secrets.AUTOMATION_APP_PRIVATE_KEY }}
    # with:
    #   sync-templates: true   # also bootstrap template files for new repos
```

### Vendored File Sync (`vendored-file-sync.yml`)

Runs a caller-provided refresher command for repo-specific vendored files,
checks the configured paths for drift, and optionally opens or updates a PR
using [`actions/open-pr/`](../actions/open-pr/README.md).
The caller controls token permissions: grant `contents: read` for validation,
or `contents: write` and `pull-requests: write` when `create-pr: true`.

Use the same refresher command in two places:

- **Scheduled/manual maintenance:** call this workflow with `create-pr: true`
  (the default) so refreshed vendored files land through a normal PR.
- **Pull-request validation:** call this workflow with `create-pr: false` so a
  PR that directly introduces vendored drift fails until the refreshed files
  are committed.

| Input             | Description                                                                 |
| ----------------- | --------------------------------------------------------------------------- |
| `refresh-command` | **Required.** Command that refreshes vendored files in the caller repo.     |
| `paths`           | **Required.** Newline-delimited pathspecs to watch and stage.               |
| `create-pr`       | Open/update a PR on drift. Set to `false` for validation-only PR lint.      |
| `branch`          | Working branch for the maintenance PR. Default: `chore/vendored-file-sync`. |
| `base`            | Base branch for the maintenance PR. Default: `main`.                        |
| `pr-title`        | PR title and default commit message. Default: `chore: sync vendored files`. |
| `pr-body`         | PR body (Markdown). Default: `""`.                                          |
| `labels`          | Newline-delimited labels to apply on PR creation.                           |
| `commit-message`  | Override the commit message.                                                |
| `draft`           | Open the PR as a draft. Default: `false`.                                   |
| `signoff`         | Add `Signed-off-by` trailer. Default: `false`.                              |

Outputs: `changed`, `pr-number`, `pr-url`.

**Example caller — scheduled/manual auto-remediation plus PR validation:**

```yaml
name: Vendored File Sync

on:
  pull_request:
    paths:
      - scripts/lib/**
      - scripts/update-log-sh.sh
  schedule:
    - cron: "0 6 * * 1"
  workflow_dispatch:

permissions:
  contents: read

jobs:
  validate:
    if: github.event_name == 'pull_request'
    uses: DevSecNinja/.github/.github/workflows/vendored-file-sync.yml@<sha> # v1.4.0
    permissions:
      contents: read
    with:
      refresh-command: bash scripts/update-log-sh.sh
      paths: scripts/lib/
      create-pr: false

  sync:
    if: github.event_name != 'pull_request'
    uses: DevSecNinja/.github/.github/workflows/vendored-file-sync.yml@<sha> # v1.4.0
    permissions:
      contents: write
      pull-requests: write
    with:
      refresh-command: bash scripts/update-log-sh.sh
      paths: scripts/lib/
      branch: chore/sync-vendored-log-sh
      pr-title: 'chore: sync vendored log.sh'
      pr-body: |
        Refreshes the vendored `scripts/lib/log.sh` files from upstream.
      labels: |
        automated
        vendored-file-sync
```

### Label Sync (`label-sync.yml`)

Syncs the repository's labels to the actual GitHub labels on the repo. By
default it merges the org-wide base label set
(`.github/labels-base.yaml`, kept current by config-sync) with the
repository's own `.github/labels.yaml`. Either file is optional —
whichever exist are merged, and with `delete-other-labels` (default
`true`) any label not present in the union is removed.

`scripts/label-sync/sync-labels.sh` applies the files with `gh label` (no
third-party action). A label is edited when one of the same name exists (names
match case-insensitively), renamed from the first existing label listed in its
`aliases` so issues and pull requests keep it, and created otherwise. A label
without a `description` keeps the one it has. With `delete-other-labels`, a
leftover alias of a label that already exists is not deleted (that would
unlabel its issues); the run warns so you can move them by hand. Each file must
be a YAML list (`[]` for none), and colours six-digit hex strings; quote them
in YAML.

| Input                 | Description                                                       |
| --------------------- | ----------------------------------------------------------------- |
| `base-labels-file`    | Shared base labels file. Default: `.github/labels-base.yaml`.     |
| `labels-file`         | Repo-specific labels file. Default: `.github/labels.yaml`.        |
| `delete-other-labels` | Delete labels not present in the config file(s). Default: `true`. |

**Example caller:**

```yaml
jobs:
  label-sync:
    uses: DevSecNinja/.github/.github/workflows/label-sync.yml@<sha> # v1.0.0
    permissions:
      contents: read
      issues: write
```

### CI failure issue (`ci-failure-issue.yml`)

Keeps one issue per failing workflow. Called on `workflow_run` (completed) for
every other workflow on the default branch, it opens an issue labelled
`ci-failure` when a run fails, times out or fails to start, comments on it on
every further failure (run link, failed jobs and their first failed step) and
closes it when the workflow passes again. The issue is found by the marker
`<!-- ci-failure workflow=<workflow path> -->` in its body, through the REST
issue list (no search index lag). repo-steward's health domain uses the same
marker for failures a workflow can't report itself (a run that never starts, a
schedule GitHub stopped delivering), so the two never duplicate an issue.

`scripts/ci-failure-issue/sync.sh` does the work with `gh` and `jq` (no
third-party action). The job's `if:` keeps it free unless there is something
to do: it skips pull request runs, GitHub's agent runs (`dynamic/agents/*`),
repos with issues off, and green runs on private repos (repo-steward closes
their recovered issues). Public repos run it for green runs too, to close the
issue (standard runners are free there).

| Input   | Description                                 |
| ------- | ------------------------------------------- |
| `label` | Label of the issues. Default: `ci-failure`. |

**Example caller** (repo-steward ships it to the fleet):

```yaml
on:
  workflow_run:
    workflows: ["**", "!CI failure issue"]
    types: [completed]
    branches: [main]
permissions: {}
concurrency:
  group: ci-failure-issue-${{ github.event.workflow_run.workflow_id }}
  cancel-in-progress: false
jobs:
  sync:
    uses: DevSecNinja/.github/.github/workflows/ci-failure-issue.yml@<sha> # vX.Y.Z
    permissions:
      actions: read
      contents: read
      issues: write
```

The caller's `name:` must match its `!` pattern, so it never watches itself.
Handlers can run out of order (overlapping runs, re-runs), so the script acts
only when the triggering run is still the workflow's newest decisive run on the
branch: an older green run never closes a newer failure's issue. A successful
rerun of the latest failure closes its issue, even if a newer run is still in
progress.

### Link check (`links.yml`)

Checks the links in Markdown and HTML files with
[lychee](https://github.com/lycheeverse/lychee) through
`lycheeverse/lychee-action`. One job runs per event:

- **Pull requests** (`Check changed files`): only the files the PR adds or
  changes are checked (every file when the PR adds, edits or deletes the
  lychee config or `.lycheeignore`), and a
  broken link fails the check. When the PR changes no matching file, lychee
  doesn't run.
- **Schedule and `workflow_dispatch`** (`Check all files`): every file is
  checked (dot directories such as `.github/` included) and broken links
  never fail the run. Instead the job keeps one
  rolling issue, labelled `broken-links` and found by the marker
  `<!-- broken-links -->` (the `ci-failure-issue` pattern, no third-party
  action): it opens it, replaces its body with the latest report and closes it
  once every link passes. Only a run on the default branch touches the issue;
  a dispatch on another branch reports in the job summary. A lychee error that
  isn't a link result (exit code 1 or 3: a bad config, a crash) fails the run,
  so the CI failure issue reports it.

`scripts/links/inputs.sh` picks the files (`git diff` of the PR's merge commit
against its base parent, filtered by `paths`, with glob characters in file
names escaped) and the lychee arguments;
`scripts/links/sync-issue.sh` keeps the issue. The repository's `lychee.toml`
is used when it exists, else the shared
[`scripts/links/lychee.toml`](../scripts/links/lychee.toml): every 2xx and 429
are valid, retries with backoff, a 20 s timeout and at most 4 requests per host
at a time absorb flaky hosts (github.com answers the odd 5xx under load), a
browser-like user agent, and excludes for example, local and private addresses,
the release-please compare and tag links that 404 until a release PR merges,
and sites that answer 403 to CI runners (the Cloudflare dashboard, npm's website).
lychee doesn't merge configs, so a repository config replaces the shared one:
start from a copy. Responses are cached in `.lycheecache` (`actions/cache`;
error statuses are never cached, so a broken link is re-checked on every run)
and github.com links use the job's `GITHUB_TOKEN` against rate limits.

Repo-specific settings never go in `args`:

- **URL excludes** go in the repository's `.lycheeignore`, one regex per line
  (for example `^https://www\.plex\.tv/claim/`). lychee reads it from the
  repository root next to either config, so a repository keeps the shared
  config and only lists its own excludes. `tests/links-lychee.sh` checks this
  with the pinned lychee.
- **Root-relative links** (`/docs/a.md`, Hugo's `/images/…`) need `root-dir`,
  the repo-relative directory they resolve from (`.` or `static`). The
  workflow passes lychee the absolute physical path, and rejects a directory
  (or symlink) that resolves outside the checkout.
- **Files not to check** go in `exclude-paths`, one regex per line, matched
  against repo-relative paths such as `services/a/README.md` (no `./`) in both
  modes, for example `^services/[^/]+/README\.md$`. Changed file names are
  glob-escaped where lychee would misread them (`#`, `:`, whitespace, a leading `~`, `[]*?`),
  so `#notes.md` isn't a comment and `docs:a.md` isn't a URL. `paths` entries
  write those characters escaped (`[#]`, `[~]`, `[:]`).

| Input            | Description                                                                                       |
| ---------------- | ------------------------------------------------------------------------------------------------- |
| `lychee-version` | **Required.** lychee version, e.g. `0.24.2` (`# renovate: datasource=crate depName=lychee`).      |
| `paths`          | Newline-separated globs of the files to check. Default: `**/*.md` and `**/*.html`.                |
| `root-dir`       | Repo-relative directory that root-relative links resolve from. Default: none.                     |
| `exclude-paths`  | Newline-separated regexes of repo-relative file paths to skip. Default: none.                     |
| `args`           | Escape hatch: extra lychee arguments, evaluated in a shell. Prefer the inputs above.              |
| `config`         | The repository's lychee config. Default: `lychee.toml` (the shared config when it doesn't exist). |
| `label`          | Label of the broken-links issue. Default: `broken-links`.                                         |

**Example caller** (`workflow-templates/links.yml`):

```yaml
on:
  pull_request:
    paths: ["**.md", "**.html", "lychee.toml", ".lycheeignore", ".github/workflows/links.yml"]
  schedule:
    - cron: "23 5 * * 1"
  workflow_dispatch:
permissions: {}
jobs:
  links:
    uses: DevSecNinja/.github/.github/workflows/links.yml@<sha> # vX.Y.Z
    permissions:
      contents: read
      issues: write # the scheduled job only
    with:
      # renovate: datasource=crate depName=lychee
      lychee-version: "0.24.2"
```

The `paths` filter keeps PRs without documentation changes from starting a
runner; keep it in step with the `paths` input. The check isn't meant to be a
required status check (see [path filters](workflow-trigger-conventions.md#path-filters)).
Private repositories adopt it only on request, for the Actions minutes.

lychee-action runs `eval lychee … ${ARGS}` with `ARGS` unquoted, so the shell globs each word against the checkout first: a word with `*`, `?` or `[` could expand to a file name a pull request controls. The workflow therefore passes every value (config, inputs file, `root-dir`, `exclude-paths`) through `$GITHUB_ENV` and puts only `"$DEVSECNINJA_LINKS_…"` references in `args`; `tests/links-lychee.sh` reproduces the attack. The `args` escape hatch is appended as written, so keep glob characters out of it. `args` is evaluated in a shell by lychee-action, and `${{ github.workspace }}`
is empty in a reusable workflow call's `with:`; the inputs above avoid both.
Label Sync keeps the `broken-links` label,
because the org-wide `labels-base.yaml` declares it; a custom `label` needs an
entry in the repository's `.github/labels.yaml`. Otherwise Label Sync deletes
it, and the scheduled run can no longer find the open issue: a clean run
leaves it open, and the next run with broken links opens a second one.

### Labeler (`labeler.yml`)

Auto-labels pull requests and issues based on path patterns
(`pr-labeler.yaml`) and keyword rules (`issue-labeler.yaml`). Issues authored
by `renovate[bot]` are skipped (v3.3.0+): Renovate rewrites its Dependency
Dashboard on nearly every run, and each `issues: edited` event would otherwise
bill a run.

`github/issue-labeler` builds a JavaScript `RegExp` from each rule and ANDs the
rules listed under a label. The synced `issue-labeler.yaml` therefore writes
case-insensitive rules as `'/pattern/i'` (inline `(?i)` flags throw and abort
the run) and keeps one alternation per label.
`tests/issue-labeler-config.py` checks both and runs sample issues through the
rules.

**Example caller:**

```yaml
jobs:
  labeler:
    uses: DevSecNinja/.github/.github/workflows/labeler.yml@<sha> # v1.0.0
    permissions:
      contents: read
      pull-requests: write
      issues: write
```

config-sync overwrites the synced `pr-labeler.yaml` in every repository, so
its path rules don't assume a layout. `area/apps` matches files under a
conventional source root (`src/`, `app/`, `apps/`, `services/`, `packages/`,
`crates/`, `lib/`, `cmd/`, `pkg/`, `internal/`, `backend/`, `frontend/`),
except docs, scripts, tests and hidden directories at any depth, Markdown and
shell scripts. Docs, config, CI and infrastructure files never get it.
`tests/pr-labeler-config.py` runs changed-file lists from the fleet's layouts
through the rules.

### Assign Issue to CODEOWNERS (`assign-issue-to-codeowners.yml`)

Assigns newly-opened issues (or a specific issue when triggered manually) to
the users listed in CODEOWNERS.

**Example caller:**

```yaml
jobs:
  assign:
    uses: DevSecNinja/.github/.github/workflows/assign-issue-to-codeowners.yml@<sha> # v1.0.0
    with:
      issue-number: ${{ inputs.issue-number || 0 }}
    permissions:
      contents: read
      issues: write
```

---

## Composite actions

Composite actions live in `actions/` and run **inside the caller's job**.
Use them when the action needs to operate on the caller's working tree,
OIDC subject, or pre-existing job state — things a reusable workflow
(which runs on its own runner) cannot see.

Pin the `uses:` ref to a full commit SHA with a version comment, just
like reusable workflows.

### AI commits badge (`actions/ai-commits-badge/`)

Generates compact badges, Shields endpoint JSON, statistics and theme-aware
README cards from complete Git history. Measures recognized AI authors and
co-author trailers, excludes merges and automation bots, and exposes the
percentage and counts as step outputs. Publishing stays with the caller.

See [`actions/ai-commits-badge/README.md`](../actions/ai-commits-badge/README.md)
for attribution caveats, inputs and docs-site or standalone Pages examples.

### Test report (`actions/test-report/`)

Reads the JUnit XML that test runners write and shows the results on the run
page: a job summary with counts per suite and the failed tests, plus `::error`
annotations at the failing lines. Standard library only, no permissions; run
it with `if: always()` after the tests. See
[`actions/test-report/README.md`](../actions/test-report/README.md) and
[ADR 0014](design-decisions/0014-own-test-report-action.md).

### Open PR (`actions/open-pr/`)

Opens (or updates) a pull request from the current working tree.
Use it whenever a job has produced changes that should land via PR
review rather than a direct push to a protected branch — signing,
formatting, generated-content updates.

Key properties:

- With `commit-method: api`, commits through the GraphQL
  `createCommitOnBranch` API, so GitHub signs the commit and the PR passes
  a "require signed commits" ruleset. The default, `commit-method: git`,
  keeps the unsigned local commit and force-push. See the action README
  for the API method's limits (no new executable bits, symlinks or very
  large changes).
- Uses only the preinstalled `git`, `jq` and `gh`; no third-party action.
- Default `GITHUB_TOKEN` does not retrigger workflows on the bot's
  commit, so it is safe inside loops like sign-on-push.
- Reuses the existing PR (replaces its branch with the new commit) when
  one already exists for the same `branch -> base` pair, so repeat runs
  do not spam duplicate PRs.
- Leases every branch update against the tip it read, so a concurrent
  push is never overwritten and an existing working branch (an open PR,
  or a branch left behind after merge) is updated instead of rejected as
  "stale info" (fixed in v3.3.0). When the branch already holds the same
  changes on the same base, nothing is written so the PR's CI does not
  re-run.
- Branch protection on the base branch stays fully enforced.

| Input            | Required | Default                     | Description                                                          |
| ---------------- | -------- | --------------------------- | -------------------------------------------------------------------- |
| `branch`         | yes      | —                           | Working branch to create or replace.                                 |
| `title`          | yes      | —                           | PR title (also default commit message). Conventional Commit subject. |
| `base`           | no       | `main`                      | Branch to merge into.                                                |
| `body`           | no       | `""`                        | PR body (Markdown).                                                  |
| `commit-message` | no       | `title`                     | Override the commit message.                                         |
| `paths`          | no       | `.`                         | Newline-delimited pathspecs to `git add`.                            |
| `labels`         | no       | `""`                        | Newline-delimited labels.                                            |
| `draft`          | no       | `false`                     | Open as draft.                                                       |
| `signoff`        | no       | `false`                     | Add `Signed-off-by` trailer.                                         |
| `commit-method`  | no       | `git`                       | `git` = unsigned local commit and push; `api` = signed API commit.   |
| `if-no-changes`  | no       | `skip`                      | `skip` = exit 0; `fail` = error when nothing to commit.              |
| `git-user-name`  | no       | `github-actions[bot]`       | Author name for `commit-method: git`, and the sign-off.              |
| `git-user-email` | no       | github-actions[bot] noreply | Author email for `commit-method: git`, and the sign-off.             |
| `github-token`   | no       | `${{ github.token }}`       | Token for the commit and `gh`. Use an App token to retrigger CI.     |

Outputs: `changed`, `created`, `pr-number`, `pr-url`.

**Example caller — sign artifacts and open a PR:**

```yaml
name: Sign Scripts
on:
  push:
    branches: [main]
    paths: ['**.ps1']

jobs:
  sign:
    runs-on: windows-latest
    permissions:
      contents: write
      pull-requests: write
    steps:
      - uses: actions/checkout@v6
        with: { fetch-depth: 0 }

      - name: Sign scripts
        shell: pwsh
        run: ./sign.ps1

      - uses: DevSecNinja/.github/actions/open-pr@<sha>
        with:
          branch: chore/sign-scripts
          title: 'chore: sign scripts'
          paths: '**/*.ps1'
          labels: |
            automated
            chore
```

See [`actions/open-pr/README.md`](../actions/open-pr/README.md) for full
documentation and more examples.

### Harden runner (`actions/harden-runner/`)

Wraps `step-security/harden-runner` for runtime monitoring and optional egress
blocking inside the caller's job. This is a composite action rather than a
reusable workflow because runner hardening has to execute in the same job as the
build, test, or release steps it protects.

Start in audit mode, review the observed egress, then switch high-value jobs to
block mode with explicit `allowed-endpoints`.

See [`actions/harden-runner/README.md`](../actions/harden-runner/README.md) and
[ADR 0002](design-decisions/0002-runtime-ci-hardening.md).

### Release publish (`actions/release-publish/`)

Generates Conventional-Commit release notes via `git-cliff` and creates
an immutable GitHub Release with optional asset upload and preset notes
blocks. Composite (not reusable workflow) so any preceding
`actions/attest-build-provenance` step in the caller's job stays bound
to the caller's OIDC subject. See
[`actions/release-publish/README.md`](../actions/release-publish/README.md).

---

## Workflow templates

The `workflow-templates/` directory contains starter workflows that appear in
the GitHub UI under **Actions → New workflow** for repositories in this
organisation. Each template has a matching `.properties.json` file that
provides the display name, description, and category shown in the picker.

| Template                         | Purpose                                |
| -------------------------------- | -------------------------------------- |
| `lint.yml`                       | Linting pipeline, by visibility        |
| `pages.yml`                      | GitHub Pages deploy and PR previews    |
| `release.yml`                    | GitHub Release on tag push             |
| `release-please.yml`             | App-authenticated release PRs and tags |
| `config-sync.yml`                | Weekly config drift sync               |
| `label-sync.yml`                 | Sync labels from `.github/labels.yaml` |
| `labeler.yml`                    | Auto-label PRs and issues              |
| `links.yml`                      | Link check with a broken-links issue   |
| `assign-issue-to-codeowners.yml` | Assign issues to CODEOWNERS            |

---

## Config sync

### Auto-synced files (`config-sync/files/`)

These files are kept identical across all repositories. The `config-sync.yml`
workflow opens a PR whenever a repo's copy drifts from the source. **Do not
edit these files in individual repos** — submit a change here instead.

The directory tree mirrors the layout in the calling repo: a file at
`config-sync/files/<path>` is synced to `<repo>/<path>`. To opt a single
repo out of a specific path, list it in `.github/.config-sync-ignore` at
the repo root.

| File                                                           | Purpose                                                |
| -------------------------------------------------------------- | ------------------------------------------------------ |
| `.editorconfig`                                                | Editor formatting defaults                             |
| `.github/CODEOWNERS`                                           | Canonical CODEOWNERS (default `@DevSecNinja`)          |
| `.github/instructions/devsecninja-conventions.instructions.md` | Org engineering conventions for AI agents (generated)  |
| `.github/instructions/untrusted-repositories.instructions.md`  | When agents may execute code (generated)               |
| `.github/instructions/writing-style.instructions.md`           | Writing style for agent-written prose (generated)      |
| `.github/labels-base.yaml`                                     | Base label set synced to all repos                     |
| `.gitleaks.toml`                                               | Gitleaks with its default rules                        |
| `.lefthook/shared.toml`                                        | Shared lefthook commands that `.lefthook.toml` extends |
| `.markdownlint.yaml`                                           | Markdown lint rules                                    |
| `.shellcheckrc`                                                | ShellCheck configuration                               |
| `.yamlfmt.yaml`                                                | yamlfmt formatting rules                               |
| `.yamllint.yaml`                                               | yamllint rules                                         |
| `dprint.json`                                                  | dprint Markdown formatter config                       |
| `issue-labeler.yaml`                                           | Issue auto-label rules                                 |
| `pr-labeler.yaml`                                              | PR auto-label rules                                    |

### Org-wide AI instructions (ai-toolkit)

The Copilot instructions that every repository should carry come from
[`DevSecNinja/ai-toolkit`](https://github.com/DevSecNinja/ai-toolkit), which
stays the single source of truth. Config-sync delivers them to the repos that
don't install ai-toolkit themselves:

1. This repository installs the ai-toolkit instructions through APM, each
   pinned by subpath in `apm.yml`. `apm install` materializes them into
   `.github/instructions/`.
2. [`config-sync/sync-ai-toolkit-instructions.sh`](../config-sync/sync-ai-toolkit-instructions.sh)
   copies the org-wide ones to `config-sync/files/.github/instructions/` and
   adds a provenance marker after the front matter. The
   [APM Materialize](../.github/workflows/apm-materialize.yml) workflow runs it
   after every `apm install`, so a Renovate bump of ai-toolkit produces one
   materialize PR that updates both. `mise run test` fails when the copies are
   stale.
3. Config-sync writes them to `<repo>/.github/instructions/` in every caller.

| Instruction               | Why                                                                              |
| ------------------------- | -------------------------------------------------------------------------------- |
| `devsecninja-conventions` | Org engineering rules: PR titles, an issue per PR, reviewable PRs, pre-PR checks |
| `untrusted-repositories`  | When agents may execute repository code; `devsecninja-conventions` requires it   |
| `writing-style`           | How agents write docs, commit messages and PR descriptions                       |

To change which instructions are synced, edit the list at the top of the
script and run it.

**Provenance marker.** Each synced copy carries one line that names the
ai-toolkit release it came from, so drift checks (such as
DevSecNinja/repo-steward#29) can compare a repo's copy with the current one
without parsing the body:

```markdown
<!-- config-sync: source=DevSecNinja/ai-toolkit ref=v0.9.1 commit=446c325d… path=.github/instructions/devsecninja-conventions.instructions.md; generated by DevSecNinja/.github, do not edit (change ai-toolkit instead) -->
```

**Repos that install ai-toolkit through APM** keep APM as the only writer.
A repo that installs the whole package (for example `az-vm-start-stop`) gets
none of these copies, even for instructions its pinned release doesn't ship
yet. A repo that pins primitives by subpath, as `DevSecNinja/.github` does,
keeps the instructions it pins and still receives the others from
config-sync. `DevSecNinja/ai-toolkit` itself is skipped. Two cases need a
manual step:

- A caller pinned to a config-sync release from before this skip would still
  sync the files. Add the paths to its `.github/.config-sync-ignore`, or bump
  the pin.
- A repo that already has synced copies and then pins them through APM:
  delete them before `apm install`, otherwise APM keeps them as locally-authored files
  and skips its own deploy.

### Templates (`config-sync/templates/`)

These are **starting-point** files. Config-sync copies them only when the
caller sets `sync-templates: true` and the file does not exist yet; it never
overwrites them. `renovate.json5` is always bootstrapped: it is a stub that
extends [`.renovate/default.json5`](#consuming-the-preset) and holds the
repository's own Renovate rules. `.gitattributes` is always bootstrapped too:
it makes LF the line ending of every text file, and each sync warns when an
existing `.gitattributes` has no LF default. `.lefthook.toml`, which loads the
shared hooks, is always bootstrapped as well, unless the repository has a
lefthook config under another name; each sync warns when an existing lefthook config doesn't load
`.lefthook/shared.toml`. See
[`config-sync/templates/README.md`](../config-sync/templates/README.md) for
details.

A template that holds shared settings stays a thin, repo-owned file that loads
a synced one, so fixes to the shared part still reach every repo: the
`.lefthook.toml` template extends the synced `.lefthook/shared.toml`
([ADR 0018](design-decisions/0018-shared-lefthook-hooks.md)), as
`renovate.json5` extends the central preset.

---

## Renovate configuration

The `.renovate/` directory contains shared Renovate preset fragments imported
by individual repositories via their `renovate.json5`.

| Preset                    | Purpose                                                            |
| ------------------------- | ------------------------------------------------------------------ |
| `default.json5`           | Org defaults: `config:recommended` plus every non-opt-in preset    |
| `base.json5`              | Core scheduling, rebase and PR settings                            |
| `autoMerge.json5`         | Auto-merge rules for non-major updates                             |
| `groups.json5`            | Dependency grouping, including the weekly all-non-major batch      |
| `labels.json5`            | Label assignment for Renovate PRs                                  |
| `packageRules.json5`      | Per-ecosystem rules (and opt-outs from the weekly batch)           |
| `customManagers.json5`    | Custom regex managers (e.g. `mise-version` in workflow files)      |
| `semanticCommits.json5`   | Commit types, scopes and PR titles for Renovate PRs                |
| `go.json5`                | **Opt-in.** `go mod tidy` after Go module updates (Go source only) |
| `typescript-eslint.json5` | **Opt-in.** Caps `typescript` to the typescript-eslint peer range  |
| `private.json5`           | **Opt-in.** Private repos: fewer CI runs per Renovate PR           |

### Batching and schedule

To keep Actions minutes down (every Renovate push re-runs the repository's
CI), Renovate batches its work
([ADR 0010](design-decisions/0010-batch-renovate-updates-to-save-actions-minutes.md)):

- **One weekly PR for all non-major updates** — `renovate/all-non-major`
  ("all non-major dependencies"). It overrides the specific groups (go, vite,
  postgres, chezmoi) for non-major updates, which therefore still land
  together; those groups keep their own PR for major updates only.
- **Not batched:** major updates (separate, manual; in private repositories
  that extend `private.json5`, only after a tick on the Dependency Dashboard,
  so an unapproved major costs no CI), pins (separate, no soak), dprint plugins (separate, soaked), vulnerability fixes
  (separate, at any time, 5-day soak), `docker-gated-` images (separate, so the
  [ADR 0005](design-decisions/0005-pr-age-cooldown-for-untrusted-timestamps.md)
  cooldown keeps working), the dotfiles devcontainer image (branch
  automerge at any time), and the `jdx/mise` version pins (`min_version` in
  `.mise.toml` and annotated mise versions in workflows, branch
  `renovate/mise`). Renovate hands every updated dependency of `.mise.toml`
  to `mise lock`, which rejects `jdx/mise` because it is not a `[tools]`
  entry; sharing a branch with mise tool updates would leave `mise.lock`
  stale and break every locked `mise install`.
- **Schedule:** one window, Saturday 00:00–07:59 (Europe/Amsterdam), for
  creating branches and PRs. With `updateNotScheduled: true` (Renovate's
  default), open PRs are still rebased and updated outside it, so a PR that
  falls behind or conflicts mid-week is fixed without waiting for Saturday.
  Automerge is not tied to the window — GitHub merges as soon as the
  required checks pass.
- **Lock file maintenance:** monthly, on the first day of the month (its
  automerge PR may merge outside the window). APM locks
  (`apm.lock.yaml`) are left out: the `apm-materialize` workflow refreshes them
  with `apm install` after every `apm.yml` change on `main`
  ([APM Sync onboarding](apm-sync-onboarding.md)).
- **Rebasing:** `rebaseWhen: "auto"` (Renovate's default,
  [ADR 0013](design-decisions/0013-rebase-automerge-branches-when-behind.md)).
  An automerge PR that falls behind `main` — or any PR in a repository that
  requires up-to-date branches — is rebased on Renovate's next run, also
  outside the window (`updateNotScheduled: true`). Only where branches must be up to date (the standard for public
  repositories) is every automerged update guaranteed to be tested against
  the latest `main`; elsewhere GitHub's native automerge can merge a
  behind-base PR before Renovate rebases it. No per-repository override is
  needed. `docker-gated-` PRs keep `rebaseWhen: "conflicted"` to save CI runs
  while they soak (a Renovate rebase no longer restarts their cooldown clock,
  but "Update branch" does); repositories that require `pr-cooldown`
  therefore keep "require branches to be up to date" off for now.
- **Private repositories** (opt-in,
  [ADR 0019](design-decisions/0019-private-repo-renovate-preset.md)): they pay
  for Actions minutes and, on GitHub Free, cannot require up-to-date branches,
  so a repository extends `private.json5` after the default preset:

  ```json5
  extends: [
    "github>DevSecNinja/.github//.renovate/default.json5",
    "github>DevSecNinja/.github//.renovate/private.json5",
  ],
  ```

  It rebases a branch only when it conflicts (`rebaseWhen: "conflicted"`),
  lists new majors on the Dependency Dashboard until the owner ticks them
  (security fixes are exempt), and updates open major PRs only in the Saturday
  window (`updateNotScheduled: false` for majors only: Renovate merges
  automerge PRs itself in these repositories and would not merge them outside
  the window). The schedule, the weekly group, lock-file maintenance and
  unscheduled security fixes stay as above.

### Auto-merge strategy

Renovate PRs carry no automerge label or title marker. Only PRs that need a
human get the **`merge: manual`** label: majors and the rules that turn
automerge off. A preset can't mark automerge reliably. Renovate can't remove a
label that a later rule doesn't want, so opted-out PRs carried both
`merge: auto` and `merge: manual`, and it doesn't expose the effective
`automerge` setting to its templates, so an `[automerge]` title suffix stayed
on them too. The "Automerge" line in Renovate's PR body and GitHub's auto-merge
state show what applies. The `type/*` labels from `labels.json5` (including
`type/pin` and `type/lockfile`) still tell non-major updates apart.
Code Owners are not requested as reviewers for routine Renovate PRs. Renovate
can still assign Code Owners if an automerge PR cannot merge cleanly.

**What auto-merges (minor + patch, via GitHub platform automerge):**

| Ecosystem                         | Scope                                       | Condition                      |
| --------------------------------- | ------------------------------------------- | ------------------------------ |
| GitHub Actions                    | `actions/*`, `docker/*`, `github/*`         | All versions                   |
| Docker images                     | All                                         | Current version ≥ 1.0          |
| GitHub releases                   | All                                         | Current version ≥ 1.0          |
| Mise tools                        | All                                         | Current version ≥ 1.0          |
| npm                               | All                                         | Current version ≥ 1.0          |
| pip                               | All                                         | Current version ≥ 1.0          |
| Go modules                        | All                                         | Current version ≥ 1.0          |
| DevSecNinja devcontainer (digest) | `ghcr.io/devsecninja/*`                     | Always (no wait time)          |
| Actions pinned to a branch        | `DevSecNinja/*` with `# main`/`# master`    | Digest, weekly non-major batch |
| Dotfiles devcontainer image       | `ghcr.io/devsecninja/dotfiles-devcontainer` | Always (own PR, any time)      |
| Lock file maintenance             | All                                         | Monthly (own PR)               |

**What does NOT auto-merge:**

- Major version updates (all ecosystems)
- Pre-1.0 packages (`0.x` — semver minor can introduce breaking changes)
- GitHub Actions from untrusted organisations
- Digest-only updates (disabled for supply-chain safety, except DevSecNinja devcontainer images and actions pinned to a branch)
- Third-party actions pinned to a branch (`# main`): digest updates get their own PR labelled `merge: manual`

### Safety nets

- **14-day `minimumReleaseAge`** on all dependency updates — ensures community
  vetting before adoption.
- **The mise floor trails by 30 days.** `min_version` in `.mise.toml` is the
  oldest mise that may run the repository locally. It gets
  `minimumReleaseAge: "30 days"` (depType `mise-min-version`), so Renovate
  proposes the newest mise release that is at least 30 days old. Package
  managers such as WinGet ship mise releases days after GitHub, and a 14-day
  floor regularly failed locally with `mise version X is required`. The mise
  version that CI workflows install keeps the 14-day soak, because CI installs
  it fresh. Both still share the `renovate/mise` branch. Renovate never lowers
  a pin: when a repository needs a newer mise feature, raise `min_version` by
  hand.
- **CI must pass** — `platformAutomerge: true` uses GitHub's native
  auto-merge, which respects required status checks.
- **Exceptions with their own PR** — `ghcr.io/devsecninja/dotfiles-devcontainer`
  (with `ignoreTests: true`) and lock file maintenance automerge through their
  own PR, never a direct push to `main`: a ruleset that requires pull requests
  rejects Renovate's branch automerge.
  The dotfiles devcontainer rule also sets `schedule: ["at any time"]` so it
  ignores the global schedule and can merge whenever a digest update lands.
- **Security fixes soak for 5 days.** `vulnerabilityAlerts` (GitHub and OSV
  alerts) sets `minimumReleaseAge: "5 days"` instead of the 14-day soak.
  Anyone can file an advisory, so a "security fix" can itself be a malicious
  release; 5 days gives it time to be yanked or flagged. The top-level
  `minimumReleaseAgeBehaviour: "timestamp-required"` keeps a fix without a
  release timestamp from counting as soaked. Renovate applies
  `vulnerabilityAlerts` after every package rule, so it must not set the
  behaviour itself: `docker-gated-` images keep `timestamp-optional` and their
  14-day `pr-cooldown` soak, also for security fixes
  (`tests/renovate-security-soak.sh`).
- **Schedule** — Renovate only opens and updates PRs on Saturday mornings,
  except vulnerability fixes and the dotfiles devcontainer image, which can
  land at any time.
- **Digest updates disabled** — prevents merging potentially hijacked tags (except
  DevSecNinja-owned devcontainer images on `ghcr.io/devsecninja/`, which are trusted
  internal images and auto-merge immediately with no wait time). Actions pinned to a
  branch (`uses: owner/repo@<sha> # main`) are the other exception: a branch pin can
  only move by digest, so the digest disable would freeze it. Third-party branch pins
  need owner review.
- **Pins skip the soak** — `pin` and `pinDigest` updates only record the version or
  digest a repository already uses (`v4` → `v4.4.0`, `@main` → `@<sha> # main`),
  so they get `minimumReleaseAge: "0"`, their own PR (`groupName: null`, outside
  the weekly batch) and automerge. Non-Docker-Hub image pins still wait for the
  `pr-cooldown` check (ADR 0005).
- **Lock file maintenance skips the soak** — a lock refresh has no release
  timestamp, so any release-age soak would keep its `renovate/stability-days`
  check pending forever. The last rule in `.renovate/packageRules.json5` sets
  `minimumReleaseAge: null` for `lockFileMaintenance`, so manager rules such as
  the mise 14-day soak can't hold the monthly branch. npm still enforces its own
  3-day minimum release age during the refresh.
- **Our own releases skip the soak.** `DevSecNinja/.github` releases (reusable
  workflows, composite actions) get `minimumReleaseAge: "0"`: they are our own,
  reviewed and tested code, so the soak only delays fleet-wide fixes. Their
  majors stay separate, manually merged PRs (ADR 0004).
- **Abandonment exemptions** — Renovate flags packages without a release for a
  year as abandoned. Known-stable packages that trip this (for example
  `@testing-library/user-event`) are exempted by name in
  `packageRules.json5`, not per repository.
- **npm `engines` are never pinned** — `rangeStrategy: "pin"` applies to
  dependencies, but `engines` declare the supported range (`node: "^24.0.0"`)
  and use `rangeStrategy: "replace"`. The exact Node.js version for
  development and CI is pinned in `.mise.toml`.

### Version annotations

`customManagers.json5` tracks versions that no built-in manager sees, through a
`# renovate:` comment on the line above:

- **Workflows** (`.github/workflows/`, `workflow-templates/`): the next line is
  a `…version:` key. `depName=` is optional for runtime datasources, so
  `# renovate: datasource=python-version` above `python-version: [3.14]`
  tracks Python (a single-element matrix list counts as a scalar). Annotated
  `python-version` values keep their form (`3.14` becomes `3.15`) instead of
  being pinned to a patch.
- **Ansible inventory** (`ansible/inventory/`): any datasource, an optional
  `registryUrl=` and any key, e.g. Debian packages pinned per suite with
  `# renovate: datasource=deb depName=docker-ce registryUrl=https://…`.
- **Shell scripts** (`.sh`, `.bash`, `.zsh`, `.bats`, and their chezmoi
  `.tmpl` copies): the next line is a `NAME=value` assignment, optionally after
  `export`, `local`, `readonly` or `declare`. The annotation can add
  `packageName=`, `versioning=`, `extractVersion=` and `registryUrl=`, in that
  order. Without `versioning=`, the datasource's default versioning applies, so
  `datasource=docker` uses docker versioning and keeps a tag suffix such as
  `-alpine`. For an image value (`"docker.io/library/postgres:18.3-alpine@sha256:…"`)
  only the tag and digest are tracked; the image needs a registry or namespace
  path, so write `docker.io/library/redis:7.4` rather than `redis:7.4`. Other
  values keep a leading Debian epoch (`5:29.6.2-1~…`). Values that aren't plain
  literals (`"${OTHER}"`, backtick substitutions, backslash escapes) are
  skipped. Scripts without one of those extensions are not
  scanned.

All annotation managers accept CRLF line endings as well as LF.

Renovate's first-party presets, extended in `customManagers.json5`, cover three
more shapes in every repository whose `extends` chain reaches that file: the
`default.json5` stub, or a config that lists the individual presets including
`customManagers.json5`. They are:
`customManagers:githubActionsVersions` (`# renovate:` above an upper-case
`<NAME>_VERSION:` key in workflows and `action.yml`),
`customManagers:biomeVersions` (the `$schema` version in `biome.json`) and
`customManagers:makefileVersions` (`# renovate:` above `<NAME>_VERSION ?=` in
Makefiles). Each one acts only on repositories with those files.

### Devcontainer .NET SDK

Renovate's devcontainer manager tracks feature tags, not feature options, so
`customManagers.json5` tracks the `version` option of the devcontainer `dotnet`
feature (`ghcr.io/devcontainers/features/dotnet`) in `devcontainer.json` and
`.devcontainer.json`. An exact SDK version such as `"version": "10.0.405"` is
tracked as `datasource=dotnet-version depName=dotnet-sdk`: the same dependency as
a `# renovate: datasource=dotnet-version depName=dotnet-sdk` pin on
`setup-dotnet` in a workflow, so a repository's `dotnet-sdk` rules (for example
`allowedVersions: "<11.0.0"`) apply to both. Channel values (`"10.0"`, `"lts"`,
`"latest"`, `"10.0.4xx"`) are moving targets and are not tracked; pin the exact
SDK that CI uses to get updates. `//`-commented feature declarations and
`version` lines are skipped. A block comment or a nested brace inside the
feature's options (for example in a comment) stops tracking rather than risk
updating the wrong value. Renovate rewrites only the `"version": "…"` property,
so an `additionalVersions` entry with the same version stays as it is. Updates from the `dotnet-version` datasource
carry the `renovate/dotnet` label and the `dotnet` commit scope.

### Biome CLI and schema

The `biome` pin in `.mise.toml` and the `$schema` version in `biome.json` are one
release: when they differ, Biome reports "The configuration schema version does
not match the CLI version". Three rules keep Renovate from moving them apart
(ADR 0020):

- `packageRules.json5` makes the mise `biome` tool read only the
  `@biomejs/biome@x.y.z` tags of `biomejs/biome` (`extractVersion`, semver). With
  mise's default extractor the tags of Biome, `@biomejs/js-api`, `cli/` and
  `lsp/` were mixed, and Renovate never proposed a CLI update while the schema
  advanced.
- `packageRules.json5` gives npm `@biomejs/biome` (the schema, a mise `npm:`
  entry, a pre-commit hook's `additional_dependencies`) the 14-day soak of the
  CLI, over the 3 days of `config:best-practices`. Both then target the newest
  release that is 14 days old.
- `groups.json5` puts the CLI and npm Biome in one `biome` PR for majors.
  Non-majors share the weekly batch.

This is no atomic guarantee: npm and GitHub publish with two clocks and a tag
can be missing. `tests/renovate-biome-lockstep.sh` fails the test job when this
repository's pin and schema, or the pair in `config-sync/templates/`, name
different versions. A downstream repository gets the rules but not that check.
A Biome 1.x pin (`cli/v1.x.y` tags) is not read, so it gets schema updates only.

### dprint plugins

Renovate has no dprint manager, so `customManagers.json5` tracks the plugin URLs
in `dprint.json` (also `.dprint.json` and `.jsonc`) itself, with
`depType: "dprint-plugin"`:

- `https://plugins.dprint.dev/<name>-<version>.wasm` (official plugins):
  releases of `dprint/dprint-plugin-<name>`, e.g. `markdown-0.21.1.wasm`.
- `https://plugins.dprint.dev/<owner>/<repo>-v<version>.wasm` (third-party
  plugins): releases of `<owner>/<repo>`, e.g. `g-plane/malva-v0.16.0.wasm`.

Process plugins (`….json@<checksum>`) are not tracked. Plugin updates keep the
soak and automerge of other GitHub releases but get their own PR, outside the
weekly batch: a plugin update can change formatting, which fails the repository's
`lint / dprint` check until the Markdown is reformatted with `dprint fmt`. The synced `dprint.json` in
`config-sync/files/` is bumped here, and config-sync then distributes it.

### Commit types

The commit type of a Renovate PR decides whether release-please releases:
it releases only for commits in a visible changelog section, by default
`feat`, `fix`, `perf` and `revert` (`build`, `ci` and `chore` are hidden).
`semanticCommits.json5` sets the type centrally, by dependency type, so
updates that don't change what a repository ships don't release it:

| Type    | Updates                                                                                                                                                                                                                                                         | Releases |
| ------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| `fix`   | Runtime dependencies, as `config:recommended` types them: npm `dependencies`, gomod and composer `require`, pep621/poetry project dependencies, cargo `dependencies`, maven runtime scopes                                                                      | Yes      |
| `build` | Development and build tooling: `devDependencies`, `packageManager`, pep621/uv/pdm/poetry/cargo dev and build dependency groups, mise/asdf/nvm/pyenv tools, devcontainers, pre-commit hooks, PEP 723 scripts, dprint plugins, and anything in test or tool files | No       |
| `ci`    | GitHub Actions, runners and service containers, and other versions pinned in `.github/workflows/`                                                                                                                                                               | No       |
| `chore` | Everything else (Dockerfiles, compose images, `requirements.txt`, NuGet, lock-file updates and maintenance)                                                                                                                                                     | No       |

Two exceptions, where workflows or actions are the product and consumers only
get a fix through a release, stay `fix`: the `action.yml` dependencies of
`DevSecNinja/.github` and `DevSecNinja/python-bandit-scan`, and this
repository's reusable workflows, workflow templates and `config-sync/` files.
Add a repository to the `matchRepositories` list when it starts publishing an
action. Vulnerability fixes are always `fix`, whatever the dependency.

A grouped PR takes the highest type of its updates
(`chore` < `ci` < `build` < `fix` < `feat`), so the weekly batch releases only
when it contains a runtime update. Don't extend `:semanticCommitTypeAll(…)`
in a repository. Listed before the shared presets it has almost no effect,
because `base.json5`'s `config:best-practices` re-applies the
`config:recommended` rules after it: it only types updates without a package
name, such as lock-file maintenance. Listed after them, it overrides every
dependency, including runtime updates. Keep `build` and `ci` hidden in
`release-please-config.json`, or tooling updates release.

### PR titles

Renovate PR titles (and commit messages) show the version change, the way
[home-operations/renovate-presets](https://github.com/home-operations/renovate-presets)
(onedr0p's home-ops) does: `semanticCommits.json5` replaces Renovate's
`to <new>` with `(<current> ➔ <new>)` for minor and patch updates and
digests. Everything else keeps Renovate's default:

| Update                       | Title                                                                |
| ---------------------------- | -------------------------------------------------------------------- |
| Minor or patch               | `chore(container): update image ghcr.io/foo/bar (1.2.3 ➔ 1.4.0)`     |
| Digest                       | `chore(container): update image ghcr.io/foo/bar (0a1b2c3 ➔ 4d5e6f7)` |
| Major (unchanged)            | `chore(container): update image ghcr.io/foo/bar to v2`               |
| Group of several (unchanged) | `chore(deps): update all non-major dependencies`                     |
| Pin, range (unchanged)       | `… pin dependency foo to v1.2.5`, `… to 4d5e6f7`, `… to ^2.0.0`      |

Majors keep `to v2`: Renovate ignores a major after its PR is closed only
while the title stays the same, so it must not change when the current
version does. A group of several dependencies drops the version part, as
before. The arrow form only appears when every update in the PR comes from
the same version (one image in two files with different old digests gets
`… to 4d5e6f7`). Renovate also renders the version part per update to tell
targets apart, without the PR's `upgrades`; there the template stays
Renovate's default, so that comparison is unchanged.
`tests/renovate-pr-title.sh` renders these titles with Handlebars.

Tooling that reads a version from a Renovate PR title must handle the
`(<current> ➔ <new>)` form. A closed minor or patch PR comes back when the
current version changes, because its title changes with it.

### Consuming the preset

Repositories extend `default.json5`, which pulls in `config:recommended` and
the shared fragments. Config-sync bootstraps this `renovate.json5` stub from
[`config-sync/templates/`](../config-sync/templates/README.md#renovatejson5)
when a repository has none, and never overwrites it afterwards:

```json5
{
  $schema: "https://docs.renovatebot.com/renovate-schema.json",
  extends: ["github>DevSecNinja/.github//.renovate/default.json5"],
  // Repository-specific settings go below.
}
```

Repository-specific `packageRules`, `customManagers` and opt-in presets go
below the `extends` entry in the same file; Renovate reads only one config
file per repository. Each config-sync run warns when `renovate.json5` no longer
extends `default.json5`.

---

## Design decisions

Architecture Decision Records are stored in
[`docs/design-decisions/`](design-decisions/README.md).

| ADR                                                               | Title                                                | Status   |
| ----------------------------------------------------------------- | ---------------------------------------------------- | -------- |
| [0001](design-decisions/0001-reusable-workflow-version-inputs.md) | Reusable workflows must not default package versions | Accepted |
