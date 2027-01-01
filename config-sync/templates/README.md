# Config Sync — files & templates

The reusable workflow `.github/workflows/config-sync.yml` pulls config
out of this directory tree. **Source layout mirrors target layout**:
a file at `config-sync/files/<path>` is synced to `<repo>/<path>`.

## `config-sync/files/`

Files here are **always** synced (overwriting any local changes) so
that `DevSecNinja/.github` is the single source of truth. Examples:

- `dprint.json` → `<repo>/dprint.json`
- `.editorconfig` → `<repo>/.editorconfig`
- `.github/CODEOWNERS` → `<repo>/.github/CODEOWNERS`
- `.github/labels-base.yaml` → `<repo>/.github/labels-base.yaml`

To opt a single repo out of a specific path, list it in
`.github/.config-sync-ignore` at the repo root. One path per line,
relative to repo root. `#` comments and blank lines are allowed.

```text
# Example .github/.config-sync-ignore
.github/CODEOWNERS
```

The `unmanaged` repo topic remains the all-or-nothing escape hatch
(the calling workflow simply isn't installed in those repos).

Paths that the calling repo deploys through APM (listed under
`deployed_files` in its `apm.lock.yaml`) are skipped automatically, as are
generated files from a package the repo installs whole through APM.

### Generated: ai-toolkit instructions

`files/.github/instructions/*.instructions.md` are not edited by hand.
`config-sync/sync-ai-toolkit-instructions.sh` generates them from the
instructions that APM materializes from `DevSecNinja/ai-toolkit`, and
stamps each one with the ai-toolkit ref and commit. Change the text in
ai-toolkit; see
[Org-wide AI instructions](../../docs/architecture.md#org-wide-ai-instructions-ai-toolkit).

## `config-sync/templates/`

These files are **starting points** for repos that need them.
They are only copied when `sync-templates: true` is set on the caller,
and only if the target path does not already exist — local edits are
never overwritten. `renovate.json5`, `.gitattributes` and `.lefthook.toml` are
the exceptions to the first rule: they are bootstrapped even without
`sync-templates`.

## .gitattributes

LF line endings for every text file, in the repository and in every
checkout, on every OS: `* text=auto eol=lf`, plus `binary` for common
binary types, LF for shell scripts and CRLF checkouts for `*.bat`/`*.cmd`
(cmd.exe misreads labels in LF batch files). It starts from the shared
`~/.gitattributes` in
[DevSecNinja/dotfiles](https://github.com/DevSecNinja/dotfiles/blob/main/home/dot_gitattributes).

Config-sync creates it when the repo has no `.gitattributes` and never
overwrites it, so the repo owns the file. Give a path that needs CRLF its own
rule at the end, where later lines win:

```gitattributes
# CRLF in the checkout, LF in the repository (e.g. Authenticode-signed scripts).
*.ps1 text eol=crlf
# Stored byte for byte: iCalendar (RFC 5545) requires CRLF.
*.ics -text
```

Each sync run warns when an existing `.gitattributes` has no LF default (the
last `*` line that sets or resets `eol` must set `eol=lf`). A repo that deliberately
uses another default lists `.gitattributes` in `.github/.config-sync-ignore`,
which also skips that warning.

Adding the file doesn't convert files already committed with CRLF; run
`git add .gitattributes` and `git add --renormalize .`, and commit both. The
shared Lint workflow's `lint-line-endings` check fails on text files committed
with CRLF or mixed line endings, except `-text` paths (see
[docs/architecture.md](../../docs/architecture.md#lint-lintyml)).

## renovate.json5

A stub that extends the org defaults in
[`.renovate/default.json5`](../../.renovate/default.json5)
(`config:recommended` plus the DevSecNinja presets). Config-sync creates it
when the repo has no `renovate.json5` and never overwrites it, so the repo's
own Renovate settings live in the same file, below the `extends` entry.

Renovate reads `renovate.json` before `renovate.json5`. Its onboarding PR adds
a bare `renovate.json` (only `config:recommended`), which would hide the org
presets, so config-sync replaces it with the stub in its sync PR. It does so
only when that leaves a working config: the `renovate.json5` stub (or the
repo's own) exists, is a regular file rather than a symlink, and isn't
excluded by `.gitignore`, and APM doesn't deploy `renovate.json`. Otherwise
the bare file stays, and config-sync warns that it doesn't extend the org
preset. A `renovate.json` with any other content is the repo's own config:
config-sync keeps it, adds no stub next to it, and warns when it doesn't
extend the org preset. List `renovate.json` in `.github/.config-sync-ignore`
to keep even a bare one.

```json5
{
  $schema: "https://docs.renovatebot.com/renovate-schema.json",
  extends: [
    "github>DevSecNinja/.github//.renovate/default.json5",
    // Opt-in presets, e.g. for repos that use typescript-eslint:
    "github>DevSecNinja/.github//.renovate/typescript-eslint.json5",
    // Private repos (after the default preset): fewer CI runs, see
    // docs/design-decisions/0019-private-repo-renovate-preset.md.
    "github>DevSecNinja/.github//.renovate/private.json5",
  ],
  packageRules: [
    {
      description: "Repo-specific rule",
      matchPackageNames: ["example"],
      enabled: false,
    },
  ],
}
```

Rules in this file are applied after the presets, so they can override the
org defaults. Changes to the default extends list land in
`.renovate/default.json5` and reach every repo without a sync PR.

A private repo adds `.renovate/private.json5` as the **last** `extends` entry
(a later preset wins), which saves Actions minutes
([ADR 0019](../../docs/design-decisions/0019-private-repo-renovate-preset.md)).
The stub does not include it, and config-sync never adds or removes it: the file
is repo-owned, and the check below only looks for the default preset.

Each sync run warns when `renovate.json5` does not extend
`github>DevSecNinja/.github//.renovate/default.json5`. Renovate reads only
the first config file it finds, so keep all Renovate config in this one file;
a `.github/.config-sync-ignore` entry for it is no longer needed.

## .mise.toml

Repos include only the tools they need. The template has a superset of
common tools. Remove entries you don’t use.

Renovate keeps `min_version` about 30 days behind the latest mise release, so
a mise from WinGet or another package manager that ships releases late still
satisfies it (see
[Safety nets](../../docs/architecture.md#safety-nets)).

## .lefthook.toml

Hook commands vary by repo. Include only the hooks that match your
repo’s tech stack.

### Shared hooks

The commands every repo runs live in
[`.lefthook/shared.toml`](../files/.lefthook/shared.toml), which config-sync
**overwrites** like any file under `config-sync/files/`: actionlint, zizmor,
yamlfmt, yamllint, shellcheck, shfmt, dprint and gitleaks in `pre-commit`,
cocogitto in `commit-msg` and the conflict check in `pre-push`. A fix there
reaches every repo with the next sync PR. The repo's `.lefthook.toml` stays its
own: config-sync creates it from the template once, even without
`sync-templates`, and never touches it again. A repo that already has a
lefthook config under another name (`lefthook.yml`, `.config/lefthook.toml`,
a local-only `lefthook-local.yml` and the other names lefthook reads) keeps it
and gets no `.lefthook.toml`: lefthook reads one main config only. Each sync
warns when the repo's lefthook config doesn't load `.lefthook/shared.toml`
through its `extends`, directly or through a file it extends; list the config
in `.github/.config-sync-ignore` to keep it without the shared hooks and skip
the warning. The repo's config loads the shared file and adds the repo's hooks
(tests, Compose checks, and `checkov` and `trivy`, which the template keeps
commented out because not every repo pins them):

```toml
extends = [".lefthook/shared.toml"]

[pre-commit]
parallel = true

[pre-commit.commands.bats]
run = "bash scripts/lefthook-bats.sh {staged_files}"
glob = ["scripts/**", "tests/**", ".mise.toml"]
```

lefthook applies `extends` after the main config
([order](https://lefthook.dev/configuration/extends/)): a key the shared file
sets wins over the same key in `.lefthook.toml`, and lefthook merges the two
key by key. So the shared file sets no hook-level options (`parallel`, `piped`,
`exclude_tags`) and never sets `skip`, `only`, `exclude` or `tags` on a
command; `tests/lefthook-shared-config.sh` enforces that and checks the merge
with the pinned lefthook. A repo:

- turns a shared command off with `skip = true` under the same name, for
  example `[pre-commit.commands.shfmt]`;
- narrows one with `exclude = ["vendor/**"]` under the same name;
- replaces one by skipping it and adding its own command under another name.
  Redefining `run` or `glob` under the shared name has no effect.

A command with a `glob` runs only when a matching file is staged, so a repo
without shell scripts never needs shfmt. A repo that has them pins the tool in
`.mise.toml`, and `gitleaks` and `cocogitto` run on every commit, so every repo
pins them or skips them. Only a repo pin fixes the version. The shared commands
call `mise exec -- <tool>`: for a tool the repo doesn't pin, that runs the
version in the developer's global mise config, otherwise the binary on `PATH`,
and fails only when neither has it, as on a fresh CI runner or devcontainer.
`mise exec <tool> --` would install only the named tool, but without a repo pin
it always installs and runs `latest`, so a missing pin never shows up. The cost
of the plain form is that the first hook run in a fresh clone installs every
tool in `.mise.toml`, as `mise install` would.

lefthook ignores an `extends` path that doesn't exist, so a repo's own hooks
keep running when the file is missing, as long as every table in its
`.lefthook.toml` has its own `run`. A table that only sets `skip` or `exclude`
on a shared command has no `run` without the shared file, and lefthook then
fails every hook run with `either run, script, or group must be provided`. A
repo with such a table adopts the shared file only after the sync PR has
merged. Listing `.lefthook/shared.toml` in `.github/.config-sync-ignore` only
stops updates: a copy that config-sync already delivered stays and `extends`
keeps loading it. To stop running the shared hooks, remove the `extends` line
and any `skip` or `exclude` table for a shared command.

**Adopting it in a repo with its own `.lefthook.toml`:** first merge the
config-sync PR that delivers `.lefthook/shared.toml` and
`scripts/lefthook-stage-fixed.sh`; deleting the local commands before that
leaves the repo without those checks until the sync lands. Then add the
`extends` line at the top, delete the commands the shared file now provides
(`actionlint`, `format-yaml`, `gitleaks`, `shellcheck`, `shfmt`, `yamllint`,
`zizmor`, `dprint`, `commit-msg` `cocogitto` or its local name, and
`pre-push` `conflict-check`), and keep the rest. Where the repo's version
differed, add `skip` or `exclude` as above; such a table is also why the sync
PR has to merge first. Check that `.mise.toml` pins every shared tool the
repo's files need.

### Formatter hooks and stage_fixed

A formatter hook sets `stage_fixed = true`, so lefthook re-stages the files it
fixed and the commit records the formatted copy. Without it, `dprint fmt` or
`yamlfmt` fixes only the working tree, the commit keeps the unformatted staged
copy, and only CI's check catches it.

lefthook re-stages with `git add -- <paths>`, and Git reads `*`, `?`, `[`,
`\` and a leading `:` as pathspec syntax even after `--`, so a file named
`n[1].md` would also stage unstaged edits to `n1.md`. On a checkout with
`core.symlinks=false` (the Windows default) a symlink is a plain text file
holding its target, and a formatter that appends a newline would get a broken
target committed. config-sync ships
[`scripts/lefthook-stage-fixed.sh`](../files/scripts/lefthook-stage-fixed.sh)
for this, and every `stage_fixed` command in the shared hooks runs through it:

```toml
[pre-commit.commands.dprint]
run = "bash scripts/lefthook-stage-fixed.sh 'mise exec -- dprint fmt --allow-no-files --' {staged_files}"
glob = ["*.md", "**/*.md"]
stage_fixed = true
```

The script fails, before anything is formatted, on a path with pathspec syntax.
A failed command stages nothing, so the index is unchanged; rename the file. It
leaves symlinks out of the formatter's paths, both mode `120000` in the index
and a symlink in the working tree, the path or one of its parent directories
(which the formatter would follow, possibly
out of the repository), and
runs nothing when no path is left, because dprint and yamlfmt format the whole
repository when they get no paths. Its first argument is the command as one
string, split on whitespace and never evaluated, so it can't hold quotes or
shell syntax. End it with `--` when the tool accepts it, so a path starting
with `-` isn't read as an option. It sticks to Bash 3.2 syntax (no associative
arrays), because `bash` is Bash 3.2 on a stock macOS. `tests/lefthook-stage-fixed.sh`
covers the script and these settings in the shared hooks and the template, and
runs the script under Bash 3.2 in a `bash:3.2` container (CI needs docker or
podman; a local run without either skips that part).

The dprint hook also passes `--allow-no-files`: the shared `dprint.json`
excludes some Markdown (`CHANGELOG.md`, synced instructions), and dprint exits
14 when every path it gets is excluded. Each glob lists the root pattern
(`*.md`) as well, because `**/*.md` doesn't match `README.md` (see the glob
notes under [Test hooks](#test-hooks)). A root pattern also passes files such
as `-x.sh`, so the linters that get them (shellcheck, yamllint) take `--`
before `{staged_files}`.

The shared hooks already have these settings, so a repo that extends
`.lefthook/shared.toml` gets them with the next sync PR. A repo that keeps its
own formatter commands wraps each `stage_fixed` command as above, adds
`stage_fixed = true`, `--allow-no-files` and the `*.md` glob to its dprint
hook, and adds the root patterns to its other globs with `--` before
`{staged_files}`.

### Test hooks

Test hooks follow
[ADR 0016](../../docs/design-decisions/0016-scoped-pre-commit-tests.md):
pre-commit runs only the tests affected by the staged files, anything the hook
can't map runs the full suite, and CI always runs the full suite. Give every
test hook a `glob` and a `timeout`.

| Runner           | Scoped command                                                                   | Run the full suite when these change                                           |
| ---------------- | -------------------------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| vitest           | `vitest related --run --passWithNoTests {staged_files}`                          | `vitest.config.*`, `vite.config.*`, `tsconfig*.json`, `package.json`, lockfile |
| jest             | `jest --findRelatedTests --passWithNoTests {staged_files}`                       | `jest.config.*`, `tsconfig*.json`, `package.json`, lockfile                    |
| go test          | `go test ./...`; the test cache reruns only changed packages and their importers | `go.mod`, `go.sum` (the cache handles them)                                    |
| pytest/unittest  | Mapper: `src/pkg/x.py` → `tests/test_x.py`                                       | `conftest.py`, `pyproject.toml`, `uv.lock`, test helpers                       |
| Pester           | Mapper: `Foo.ps1` → `Foo.Tests.ps1`                                              | module manifests, shared test helpers                                          |
| bats             | Mapper: source paths → test directories                                          | `tests/**/helpers/**`, shared setup scripts                                    |
| a few test files | One command per test file, each with its own `glob`, no script                   | shared helpers, added to every command's `glob`                                |

Tool pins (`.mise.toml`, `.python-version`) belong in every fallback list. The
template has commented examples for these. With native selection, the fallback
is a second command whose `glob` lists the fallback paths. A mapper's `glob`
lists the sources, the tests and the fallback paths, so the mapper sees a
manifest or tool-pin change and runs the full suite.

How lefthook feeds the hook:

- `glob` and `exclude` filter `{staged_files}`. A command with a `glob` is
  skipped when no staged file matches, even without `{staged_files}` in `run`.
- A `**` in a `glob` matches one or more directories, not zero: `src/**/*.py`
  doesn't match `src/x.py`. List both patterns, or set
  `glob_matcher = "doublestar"`.
- `root` runs the command in a subdirectory and skips it when no staged file is
  under that directory. Globs still match from the repository root.
- Deleted files are not in `{staged_files}`, so deleting a file doesn't run its
  tests. CI catches it.
- lefthook splits a very long file list into several sequential runs, so a
  mapper must give the same answer for each part.
- `mise exec -- lefthook run pre-commit --all-files` passes every tracked file,
  which hits the fallback and runs the full suite.

Runners without their own selection use a small mapper script in the repo
(there is no shared script). The ADR has its contract: a `--print` mode,
full-suite fallback for unknown paths and shared helpers, a `timeout`, and a
rot-guard test that fails when a test directory or helper has no mapping.
[truenas-apps `scripts/lefthook-bats.sh`](https://github.com/DevSecNinja/truenas-apps/blob/main/scripts/lefthook-bats.sh)
is the reference.

### Pre-push conflict check

Repos using lefthook run a `pre-push` command that catches a merge conflict
before the push starts a CI run. config-sync ships the implementation,
[`scripts/pre-push-conflict-check.sh`](../files/scripts/pre-push-conflict-check.sh),
to every repo, and the [shared hooks](#shared-hooks) run it:

```toml
[pre-push.commands.conflict-check]
run = "bash scripts/pre-push-conflict-check.sh {1} {2}"
use_stdin = true
```

Run it with `bash`: the sync commits through the GitHub API, which can't set
the executable bit on a new file. Set `use_stdin = true`, otherwise lefthook
doesn't pass Git's ref updates to the command and a `while read` loop hangs
([lefthook docs](https://lefthook.dev/configuration/use_stdin/)). The script
needs Git 2.38 or later and uses `gh` when it is installed. It follows these
steps, and `tests/pre-push-conflict-check.sh` covers them:

1. Read the pushed refs from the hook's standard input
   (`<local ref> <local sha> <remote ref> <remote sha>` per line) and check
   each pushed commit, not `HEAD`: `git push origin feature` can run from
   another branch. Check only branch updates (`refs/heads/*`); skip tags and
   deletions (an all-zero local sha).
2. Find each branch's PR through the pulls API,
   `gh api -X GET repos/<owner>/<repo>/pulls -f head=<owner>:<branch> -f state=open`,
   when `gh` and an open PR are available (not `gh pr view <branch>`, which
   opens PR #123 for a branch named `123`, and not `gh pr list --head`, which
   ignores the head owner and stops at 30 results). Ask the pushed repository
   first, then gh's default repository (`repos/{owner}/{repo}`), which finds
   a fork's PR upstream. Use the PR only when its head
   repository is the pushed one, so another repository's PR for a branch of
   the same name is never used. The base repository is the PR URL without
   `/pull/<n>`, so a fork PR is checked against the upstream base, not the
   fork's `origin`. Without a PR, use the default branch of the pushed remote
   (as `git ls-remote --symref` names it). A stacked PR's base is the branch
   below. Read all ref updates first: when the same push also updates the
   base in the pushed repository (`git push origin main feature`, or a stacked
   base), check against the pushed commit instead of the remote's old base.
   Read the pushed repository from the URL Git passes to the hook, not the
   remote's name, when the remote's fetch URL differs from it
   (`remote.<name>.pushurl`).
3. Fetch the base into a ref unique to this run, for example
   `git fetch --quiet <base-repo-url> +refs/heads/<base>:refs/pre-push/base-$$`,
   and delete it when done. A single-branch clone or a stale `origin/<base>`
   then can't give a wrong answer, and concurrent pushes from linked worktrees
   don't overwrite each other's base. Verify both sides with
   `git rev-parse --verify --quiet` before the check, because `merge-tree`
   also exits 1 for a missing ref. No fetch may prompt: set
   `GIT_TERMINAL_PROMPT=0`, and run ssh with `-o BatchMode=yes` (appended to
   `GIT_SSH_COMMAND` or `core.sshCommand`), because OpenSSH asks for a key
   passphrase or host key on the terminal regardless.
4. Run
   `git merge-tree --write-tree --name-only refs/pre-push/base-$$ <local sha>`.
   Exit status 1 means conflicts: block the push with a clear message that
   lists the conflicting files and says to merge the base first. Exit status 0
   passes, even when the branch is behind. Any other failure (no network, no
   base, a ref that doesn't verify) warns and lets the push continue, because
   CI is still the gate.

## trivy.yaml

Base Trivy config. Add repo-specific `skip-files` entries as needed.

For a reviewed exception to one finding, add a `.trivyignore.yaml` in the
repository root instead of skipping a whole file. The shared Lint workflow
passes it to `trivy fs` with `--ignorefile`, because Trivy only reads the
default `.trivyignore`. Scope each entry to its ID and `paths`, and give it an
`expired_at` and a `statement` with the rationale and the approver.

## ruff.toml

Config for ruff, which the shared Lint workflow runs when the repo has
Python files (`lint-ruff`). It sets a 120-character line length, adds the
flake8-bandit security rules (`S`) to the defaults, lets tests assert and run
commands (`S101`, `S603`, `S607`), and skips the
same generated and vendored paths as the shared `dprint.json`. Config-sync
doesn't add it to a repo that configures ruff in `.ruff.toml` or in
`[tool.ruff]` of `pyproject.toml`, where `ruff.toml` would take precedence and
replace those settings.

## biome.json

Config for Biome, which the shared Lint workflow runs when the repo has
JavaScript, TypeScript, JSON or CSS files (`lint-biome`). It limits Biome to
those files, leaving Markdown and YAML to dprint and yamlfmt, indents with two
spaces, wraps at 120 columns, enables the recommended lint rules, respects
`.gitignore` and skips the same generated and vendored paths as the shared
`dprint.json`. Biome's other defaults (double quotes, semicolons) apply; change
them in the repo's copy. JSON allows no comments, so this note replaces the
usual template header. Config-sync doesn't add it to a repo that has
`biome.jsonc`. The `customManagers:biomeVersions` Renovate preset, part of the
shared Renovate config, updates the `$schema` version, and the shared package
rules update the `biome` pin in `.mise.toml` to the same release (both wait 14
days after a release, ADR 0020). That is no guarantee: npm and GitHub publish a
release at slightly different times and a tag can be missing, so after a
Renovate update compare the pin in `.mise.toml` with the `$schema` version in
`biome.json`. If you edit one by hand, change the other to the same version: a
schema that differs from the Biome CLI makes Biome report a mismatch.
Repositories that sync this file don't get the check that `DevSecNinja/.github`
runs on its own copy (`tests/renovate-biome-lockstep.sh`), and config-sync seeds
`.mise.toml` and `biome.json` independently, so a template can land next to an
existing counterpart with another version.

## PSScriptAnalyzerSettings.psd1

Settings for PSScriptAnalyzer, which the shared Lint workflow runs when the
repo has `*.ps1`, `*.psm1` or `*.psd1` files (`lint-psscriptanalyzer`, with the
`psscriptanalyzer-version` input). It starts from DevSecNinja/windows-iso-maker's
settings: every default rule plus approved verbs, comment-based help on
exported functions, no aliases, `ShouldProcess` for state changes and syntax
that runs on Windows PowerShell 5.1 and PowerShell 7. It skips the BOM rule
(files are UTF-8 without a BOM) and `PSUseCorrectCasing`, which crashes whole
runs until
[PowerShell/PSScriptAnalyzer#1708](https://github.com/PowerShell/PSScriptAnalyzer/issues/1708)
is fixed.
