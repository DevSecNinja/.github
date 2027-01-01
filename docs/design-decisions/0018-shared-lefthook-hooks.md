# ADR 0018: Share lefthook hooks through a synced file that each repo extends

## Status

Accepted.

## Context

Config-sync shipped the shared lefthook commands only in the
`config-sync/templates/.lefthook.toml` template. A template is copied once,
when the repo has no `.lefthook.toml`, and never overwritten, so a fix to the
shared hooks never reached a repo that already had one. The root-glob fix
(`"*.yaml"` next to `"**/*.yaml"`, because lefthook's `**/` needs at least one
directory) landed in the template in #770. truenas-apps needed its own pull
request for it, and seven repos, truenas-apps included, still miss root
patterns in their own copies. None of them uses
`scripts/lefthook-stage-fixed.sh`, which config-sync already delivers.

A synced file is overwritten on every sync, but `.lefthook.toml` also holds
each repo's own hooks: bats mappers, Compose checks, schema validation. It
can't be synced whole.

## Decision

1. **The shared commands live in `config-sync/files/.lefthook/shared.toml`**,
   which config-sync overwrites like any synced file: actionlint, zizmor,
   yamlfmt, yamllint, shellcheck, shfmt, dprint and gitleaks in `pre-commit`,
   cocogitto in `commit-msg` and the conflict check in `pre-push`. `checkov`
   and `trivy` scan the whole repository and not every repo pins them, so they
   stay in the template as repo-owned commands.
2. **Each repo's `.lefthook.toml` stays repo-owned** and loads the shared file
   with `extends = [".lefthook/shared.toml"]`. The template now holds that line,
   the hook-level options and the repo-specific examples.
3. **The shared file sets only command-level keys a repo never needs to set.**
   lefthook 2.3.1 applies `extends` after the main config and merges key by key
   ([extends](https://lefthook.dev/configuration/extends/)), so a key in the
   shared file wins and a repo can only add keys the shared file leaves unset.
   The shared file therefore sets no top-level or hook-level keys (`parallel`,
   `piped`, `exclude_tags`) and no `skip`, `only`, `exclude` or `tags`. A repo
   turns a shared command off with `skip = true`, narrows it with `exclude`, or
   skips it and adds its own command under another name.
4. **A test guards the contract and the merge.**
   `tests/lefthook-shared-config.sh` fails when the shared file sets a
   repo-owned key or the template redefines a shared command, and runs the
   pinned lefthook to check that the merged config keeps the shared `run`, the
   repo's `skip` and `exclude`, and the repo's own commands.

### Rejected: lefthook `remotes`

lefthook can load config from a Git repository
([remotes](https://lefthook.dev/configuration/remotes/)) with the same
precedence. It was rejected because:

- lefthook downloads the remote repository and caches it in the Git directory,
  refetching only when `refetch` or `refetch_frequency` asks for it, so hooks
  depend on the network and on a cache outside the reviewed tree, and offline
  or fresh devcontainers behave differently.
- The `ref` would need its own pin and Renovate rule in every repo, while
  config-sync already delivers reviewed, pinned files through a pull request.
- The shared commands call `scripts/lefthook-stage-fixed.sh` and
  `scripts/pre-push-conflict-check.sh`, which still have to be in the repo, so
  config-sync is needed either way.

### Rejected: syncing `.lefthook.toml` itself

Making the main file the synced one, with the repo's hooks in an extended
file, would also let a repo override any shared key. But the first sync would
overwrite every existing `.lefthook.toml` and drop its repo-specific hooks
before the repo moved them, so each repo would need a coordinated migration
or a `.github/.config-sync-ignore` entry before this could ship.

## Consequences

- A fix to a shared command reaches every repo that extends the file with its
  next config-sync pull request, without a pull request per repo.
- Repos with their own `.lefthook.toml` adopt it once, after their config-sync
  pull request has delivered the shared file: add the `extends` line, delete
  the duplicated commands, and add `skip` or `exclude` where they differed.
  Until then they keep their own commands; the shared file is inert without
  the `extends` line.
- A repo can't change a shared command's `run` or `glob` under the same name.
  It skips the shared command and adds its own, which keeps the deviation
  visible.
- Every shared tool a repo's files need must be pinned in its `.mise.toml`.
  `gitleaks` and `cocogitto` run on every commit, so every adopting repo pins
  them or skips them.
- lefthook ignores a missing `extends` path, so a repo's own hooks keep
  running without the shared file. Listing `.lefthook/shared.toml` in
  `.github/.config-sync-ignore` only stops updates to a delivered copy; removing
  the `extends` line stops loading it.
- A future lefthook release that changes the merge order would break the
  contract; the test runs the pinned version, so a Renovate bump surfaces it.
- Config-sync also bootstraps the template in repos without a lefthook config,
  even without `sync-templates` (#851). The template therefore keeps `checkov`
  and `trivy` as commented-out commands that a repo enables once it pins them.
