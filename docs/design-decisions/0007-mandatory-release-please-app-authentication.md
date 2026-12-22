# ADR 0007: Require GitHub App authentication for Release Please

## Status

Accepted. Amended by [ADR 0011](0011-single-automation-github-app.md): the
credentials may also come from the standard `AUTOMATION_APP_*` names, and the
Actions PR-creation setting is no longer required. The split tag publisher
configuration was corrected later: `skip-github-release: true` creates no tag,
so that pattern uses a draft release with `force-tag-creation` instead.

## Context

GitHub suppresses downstream workflow runs for events created with a
repository's `GITHUB_TOKEN`. A Release Please caller that supplied an
empty App ID could therefore fall back silently, open a release PR
without its required CI, and create a tag that did not trigger the
repository's publisher.

The central onboarding contract already requires the Release Please
GitHub App installation, an App ID, and a private key. The repository
setting that allows Actions to create and approve pull requests is not
part of it. All
known callers supply the corresponding variable and secret. Keeping a
fallback provides no supported capability and hides broken onboarding.

Repositories publish in two ways. Some let Release Please create the
GitHub Release directly. Others let Release Please create a draft release
and the tag, and hand assets, attestations, and publication to a tag-triggered
workflow. Both depend on App-authenticated events.

## Decision

The central Release Please reusable workflow requires `app-id` and
`app-private-key`. It validates that neither value is empty or
whitespace-only before minting a token. The App token action is
unconditional after that preflight, and Release Please receives only
the minted App token. There is no `GITHUB_TOKEN` fallback.

The App token and release job retain only Contents and Pull requests
write permissions; Metadata read access is automatic. Callers do not need
**Allow GitHub Actions to create and approve pull requests**: that setting
restricts only `GITHUB_TOKEN`, and the release PR is opened with the App
token (verified in repositories where it is off).

Two publication patterns are supported:

1. **Direct Release Please GitHub Release:** set
   `skip-github-release: false` and do not configure a competing tag
   publisher. This is the default for simple consumers.
2. **Split tag publisher:** set `skip-github-release: false`,
   `draft: true` and `force-tag-creation: true`, and publish from a
   workflow triggered by `push` on version tags. Release Please creates
   a draft release and pushes the tag; the publisher adds its assets
   and notes and publishes the draft. Use it only for assets,
   attestations, custom notes, or other publication work.

## Consequences

- Misconfigured callers fail before Release Please can mutate repository
  state.
- Release PRs run normal pull-request CI, and version tags can trigger
  split publishers reliably.
- Adopting the central workflow requires the App installation, both
  credentials.
- Making previously optional inputs required is a breaking reusable
  workflow contract change and requires a major central release.
- Consumer repositories do not need edits before that release because
  all currently discovered callers already pass both credentials.
