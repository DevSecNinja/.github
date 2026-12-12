# ADR 0016: Publish Pages previews from a trusted workflow run

## Status

Accepted. Builds on [ADR 0006](0006-prebuilt-artifact-deploys.md) and
[ADR 0012](0012-pages-build-github-token.md).

## Context

`pages.yml` can deploy a pull request preview to Cloudflare Pages. The deploy jobs run in the same
workflow run as the pull request's build, so credentials and the write-capable jobs share a run with
code the pull request author controls. ADR 0006 and ADR 0012 reduced that exposure, but a repository
that wants a live, rendered preview of documentation changes, with a build that never holds a
credential, still had no safe path.

## Decision

Add two reusable workflows that split building from publishing:

- The caller builds the exact pull request head on a GitHub-hosted runner with `contents: read`, no
  secrets and no persisted checkout credentials, and uploads the site as an artifact.
- `pages-preview-publish.yml` runs from the caller's `workflow_run` workflow on the default branch. It
  takes every authority decision from the GitHub API, not from the artifact: the triggering workflow
  file, run and attempt, conclusion, repository, same-repository eligibility, the one open pull request
  whose head equals the run's head, and the artifact's identity and digest.
- The artifact is untrusted static data. Trusted code from this repository downloads and extracts it
  with limits, rejects links, traversal and deployment configuration, and stages it outside the
  workspace. Nothing from the pull request is executed, installed or cached in a privileged job.
- Only the deploy job holds Cloudflare credentials, read from a dedicated GitHub environment. Resolve,
  stage and verify hold none. Only the comment jobs can write to the pull request. No job has `pages`,
  `id-token` or `deployments` permissions.
- Deployment and removal for one pull request share a concurrency group that never cancels midway and
  queues waiting jobs instead of replacing them, so a removal or comment write is never dropped. Every
  job re-checks that the pull request is open and still at the built commit.
- One bot-owned, marked comment advertises only a verified preview of the current head commit, with the
  immutable provider URL, the full source SHA and the build link.
- `pages-preview-cleanup.yml` runs from a metadata-only `pull_request_target` workflow. It checks out
  and builds nothing from the pull request.
- Callers supply expectations (pages, content, assets, navigation) as a JSON `verify-spec`, so the
  shared helpers carry no repository-specific knowledge.

Previews go to one static-only Direct Upload Pages project. No Functions, Workers, DNS or production
changes are involved, and `pages.yml` is unchanged.

## Consequences

- A pull request build can no longer reach Cloudflare credentials, and a preview can only be published
  for a commit that is still the head of an open same-repository pull request.
- Cloudflare's Pages Edit permission is account-scoped, not project-scoped. A token can edit every
  Pages project in the account. The workflows pin and validate the approved project, which prevents
  mistakes and drift but is not isolation. The operator should use an account where that is
  acceptable.
- `wrangler-action` still runs Wrangler with the token in its environment in the deploy job. The action
  and Wrangler are pinned, and the workspace stays empty so the build cannot place configuration or
  Functions next to the upload.
- The preview is a public `pages.dev` URL, and its JavaScript runs in the visitor's browser. That origin
  never sees a publisher credential.
- Adopting repositories keep two small caller workflows and an environment, and own the Wrangler
  version (ADR 0001).
- Cloudflare now recommends Workers Static Assets for new projects. Moving later changes only the upload
  and deletion calls in `scripts/pages/preview/`.

## Alternatives considered

- **Reuse `pages.yml` previews unchanged.** Rejected: credentialed jobs share a run with pull request
  code.
- **Cloudflare's Git integration.** Rejected: it builds pull request code on Cloudflare, needs a
  repository connection and gives no control over the verification and comment contract.
- **Build in `pull_request_target`.** Rejected: it runs untrusted code with a write token and secrets.
- **Artifact download links only.** Rejected: not a rendered site, and not reviewable in a browser.
- **A repository-scoped Cloudflare token.** Not available for Pages: the permission is account-wide.

See [Trusted Pages previews](../pages-preview.md) for the contract, caller examples and limits.
