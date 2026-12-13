# ADR 0016: Scope pre-commit tests to the staged files

## Status

Accepted.

## Context

Several repositories run tests in their lefthook pre-commit hook. A hook that
always runs the whole suite costs the same on a one-line docs fix as on a
change to the code under test. With many agents committing in parallel this
adds up: in truenas-apps every commit ran all 474 bats tests and the shared WSL
VM hung.
[DevSecNinja/truenas-apps#1309](https://github.com/DevSecNinja/truenas-apps/pull/1309)
changed the hook to run only the test directories that match the staged files.
Its review found two mapping gaps
([DevSecNinja/truenas-apps#1317](https://github.com/DevSecNinja/truenas-apps/issues/1317)):
a shared helper mapped to one test directory while another also loaded it, and
Compose-only changes skipped a test that checks every Compose file. Both let an
affected test be skipped without any signal.

## Decision

1. **Pre-commit hooks run only the tests affected by the staged files.**
2. **Unknown means everything.** When the hook can't tell what a change
   affects, it runs the full suite. That covers shared test helpers and setup
   files, runner and test config, dependency manifests and lockfiles, tool pins
   (`.mise.toml`, `.python-version`) and any path the mapping doesn't know.
3. **CI always runs the full suite and is the gate.** CI never calls the
   scoping logic, so a mapping gap can delay a failure to CI but can't hide it.
4. **Every test hook has a `glob` and a time guard.** The `glob` skips the hook
   when nothing relevant is staged. A `timeout` (300 seconds unless the repo
   documents another budget) makes a hung run fail instead of blocking the
   commit.
5. **Prefer the runner's own selection.** Use vitest `related`, jest
   `--findRelatedTests` or go's test cache (`go test ./...` reruns only
   packages whose inputs changed) where they exist. For runners
   without one (bats, unittest, pytest, Pester), write a mapper. When a repo
   has only a few test files, one lefthook command per test file with its own
   `glob` is enough and needs no script.
6. **Each repository owns its mapper.** There is no central mapper script.
   The mapping rules are repo-specific and only a few repositories need one.
   Revisit this when a third repository needs a mapper.

Per-runner recipes live in
[config-sync/templates/README.md](../../config-sync/templates/README.md#lefthooktoml).

### Mapper contract

A mapper is a small script the hook calls as `script {staged_files}`.

- It takes the staged paths as arguments. With `--print` it prints the selected
  tests instead of running them, so tests can check the mapping.
- It maps sources and tests explicitly, for example with a `case` statement.
  Unknown paths select the full suite.
- The hook's `glob` lists the sources, the tests and every fallback path, so
  the mapper sees a manifest, lockfile or tool-pin change and runs the full
  suite. A path outside the `glob` never reaches the mapper.
- A shared helper selects the full suite. Mapping a helper to only the tests
  that load it is allowed when a test derives that list from the `load`,
  `source` or `import` lines instead of a list kept by hand.
- It runs the selected tests under `timeout`.
- It ships with a rot-guard test that runs in pre-commit and CI and checks that:
  - every test directory or file on disk is in the mapper's full-suite list or
    on an explicit allowlist (covered by another hook, or integration and
    end-to-end tests that only CI runs);
  - every shared helper selects the full suite, or all the tests that load it;
  - representative `--print` cases give the expected selection.

## Consequences

- Commits that don't touch tested code skip tests entirely, and most others
  run a small part of the suite, so parallel agents no longer compete for the
  machine running the full suite on every commit.
- A mapping gap can let a broken test reach CI. That is accepted, because CI is
  the gate. The rot-guard test catches the common way a mapper goes stale: a
  new test directory or helper that no mapping covers.
- Deleted files are not in lefthook's `{staged_files}`, so deleting a source
  file doesn't run its tests before the commit. CI catches it.
- Native "related" selection follows imports only. Tests that depend on
  fixtures, snapshots or config read at runtime can be missed; the fallback
  globs cover config files, CI covers the rest.
- lefthook splits a very long file list into several runs. A mapper must give
  the same answer for every chunk, and may run the full suite more than once on
  a very large commit.
- pytest-testmon is not used in hooks. It keeps a database per worktree, a cold
  database runs everything anyway, and parallel agents contend on its SQLite
  file.
