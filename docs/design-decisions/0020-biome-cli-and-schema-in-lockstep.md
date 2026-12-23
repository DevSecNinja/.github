# ADR 0020: Renovate keeps the Biome CLI and its schema on one release

## Status

Accepted. Builds on [ADR 0004](0004-automerge-non-major-after-soak.md) (the
14-day soak) and [ADR 0010](0010-batch-renovate-updates-to-save-actions-minutes.md)
(one weekly batch). It adds one exception to the npm soak that
`config:best-practices` sets.

## Context

Biome reports "The configuration schema version does not match the CLI
version" when the `$schema` in `biome.json` differs from the CLI that reads it,
and code scanning raised it for this repository: the `biome` pin in
`.mise.toml` was `2.6.8` while the schema in `biome.json` had moved to
`2.6.11`. The same two files exist in `config-sync/templates/`, which
config-sync copies into other repositories. Two things in the shared Renovate
config caused the drift:

1. **The CLI was never updated.** mise resolves the short name `biome` through
   its aqua registry to the `github-tags` datasource and `biomejs/biome`, with
   the version extractor `^v?(?<version>.+)`. Biome's tags are
   `@biomejs/biome@2.6.10`, and the same repository tags `@biomejs/js-api@x.y.z`,
   `cli/v1.x.y` and `lsp/v...`. The extractor keeps the `@biomejs/biome@`
   prefix, so the tags of different packages cannot be compared, and Renovate
   proposed no update for the CLI. Checked with Renovate 45.38.0 against the
   real tags: the lookup returned `updates: []` and the current version
   `@biomejs/biome@2.6.8`.
2. **The schema soaked for 3 days, the CLI for 14.** The `$schema` version is
   tracked by `customManagers:biomeVersions` (datasource `npm`).
   `config:best-practices` gives every npm package
   `minimumReleaseAge: "3 days"` (`security:minimumReleaseAgeNpm`), and nothing
   in the shared rules restored the 14 days of ADR 0004 for npm. The schema
   therefore moved about 11 days before the CLI pin could, after every release.

Biome 2.6.11 was published on npm at 2026-12-12 14:34:49 UTC and as a GitHub
release at 14:36:07 UTC; Renovate reads npm for the schema and GitHub for the
CLI, so the two sides use two clocks and a tag can also be missing.

## Decision

- **The CLI reads its own tags.** A rule in `.renovate/packageRules.json5`
  scoped to the `mise` manager, `github-tags` and `biomejs/biome` sets
  `extractVersion: "^@biomejs/biome@(?<version>.+)$"` and `versioning: "semver"`.
  The CLI then gets real versions, GitHub release timestamps and the 14-day mise
  soak. The rule also matches the `aqua:biomejs/biome` spelling; no manager is
  added.
- **npm Biome soaks 14 days.** A later rule for the `npm` datasource and
  `@biomejs/biome` sets `minimumReleaseAge: "14 days"`, over the 3 days of
  `config:best-practices`. It covers the schema, a mise `npm:@biomejs/biome`
  entry and a pre-commit hook's `additional_dependencies`, so repositories
  without a mise pin keep schema and hook on one schedule, now 14 days.
- **Majors land in one PR.** A `biome` group in `.renovate/groups.json5`, before
  the weekly batch rule, groups the CLI and npm Biome dependencies. Non-majors
  keep landing in the weekly batch (ADR 0010), where both sides are in one
  branch; majors keep their review gate (ADR 0004) and share the
  `renovate/major-biome` branch.
- **Mismatches fail a check.** `tests/renovate-biome-lockstep.sh` checks the
  rules above and that the `biome` pin and the `$schema` version name the same
  version in this repository and in `config-sync/templates/`. A batch PR that
  proposes different versions, for example because of the two clocks or a
  missing tag, fails `mise run test` instead of merging.
- **Current versions.** Both pairs are set to `2.6.10`, the newest release that
  is 14 days old on 2026-12-23. `2.6.11` becomes eligible on 2026-12-26.

## Consequences

- Renovate proposes the CLI and the schema at the same version in the weekly
  batch, from the same 14-day soak. Verified with Renovate 45.38.0 on a
  repository with the mise pin and `biome.json` (both `2.6.8` to `2.6.10`, one
  `renovate/all-non-major` branch), on `aqua:` and `npm:` pins, on a repository
  with only `biome.json` and a pre-commit hook, and on a major update (both on
  `renovate/major-biome`).
- This is not atomic. In this repository the parity check catches a split. In a
  downstream repository that extends the shared presets, only the rules apply;
  it needs its own check if a mismatch matters there. A pin that someone edits
  by hand can still differ.
- npm Biome in every repository that extends the shared presets now soaks 14
  days instead of 3. That follows the policy of ADR 0004; the cost is that Biome
  schema and hook updates arrive about 11 days later.
- The rule reads `@biomejs/biome@x.y.z` tags only. Biome 1.x tags
  (`cli/v1.x.y`) are not read, so a repository still on Biome 1 gets no CLI
  update; its schema (npm) still updates. Biome 2 is what the shared template
  and linter use.
- The npm 3-day soak for all other npm packages is unchanged. Restoring 14 days
  for every npm package is a wider decision than the Biome mismatch and is not
  made here.

## Alternatives considered

- **Only bump the pin and schema by hand.** Rejected. It fixes today's alert and
  leaves the cause: the next release moves the schema alone.
- **Point the CLI at the `npm` datasource (`overrideDatasource`).** Rejected for
  now. It would use the same registry and clock as the schema, but it relies on
  a Renovate option that the test model of the shared rules does not read, and a
  GitHub tag filter is enough.
- **A custom manager that tracks the schema and the pin together.** Rejected. A
  parallel manager would duplicate what `customManagers:biomeVersions` and the
  mise manager already extract, and it would not help repositories that pin
  Biome in a pre-commit hook.
- **Point `$schema` at a path in `node_modules`.** Rejected. Not every
  repository installs Biome through npm, and the schema URL is what editors and
  the template use.
- **A 14-day soak for all npm packages.** Rejected as out of scope (see
  Consequences).
