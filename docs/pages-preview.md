# Trusted Pages previews

`pages-preview-publish.yml` and `pages-preview-cleanup.yml` publish a live, rendered preview of a pull
request's static site to Cloudflare Pages and keep one bot comment on the pull request current. They are
built for the case where the build runs the pull request's own code and must never hold a credential, so
the deployment happens in a separate, trusted workflow run.

They complement `pages.yml`; they do not replace it. `pages.yml` is unchanged, and so are its callers.

> [!IMPORTANT]
> The workflows are tested against local stand-ins for the GitHub and Cloudflare APIs. A real preview
> exists only after an operator creates the Cloudflare project and the GitHub environment described
> under [Operator setup](#operator-setup). Without them the publisher fails closed and never writes a
> ready comment.

## When to use which workflow

| Need                                                          | Use                                                         |
| ------------------------------------------------------------- | ----------------------------------------------------------- |
| Production deploys, or previews built by the same run         | `pages.yml`                                                 |
| Previews of pull requests whose build must have no credential | `pages-preview-publish.yml` and `pages-preview-cleanup.yml` |

`pages.yml` deploys previews from the run that built them. That is simple, but the deploy jobs then
share a run with the pull request's code. The workflows here split the two: the pull request build runs
with `contents: read` and no secrets, and a `workflow_run` workflow on the default branch publishes what
it produced.

Cloudflare now recommends Workers Static Assets for new static sites. This design uses Pages because the
preview project is a Direct Upload Pages project; moving to Workers later would change only the upload
step and the deletion calls in `scripts/pages/preview/`.

## How it works

```mermaid
flowchart LR
    A[PR build<br/>contents: read, no secrets] -->|artifact| B[workflow_run on default branch]
    B --> C[resolve<br/>GitHub API checks]
    C --> D[stage<br/>safe extraction, no secrets]
    D --> E[deploy<br/>environment secrets]
    E --> F[verify<br/>anonymous requests]
    F --> G[comment<br/>pull-requests: write]
```

1. The caller's build workflow runs on `pull_request` for the exact head commit and uploads the site as an
   artifact.
2. The caller's publisher workflow runs on `workflow_run` from the default branch and calls
   `pages-preview-publish.yml`.
3. `resolve` reads everything it trusts from the GitHub API, never from the artifact.
4. `stage` downloads the artifact and extracts it with trusted code only into a directory outside the
   workspace.
5. `deploy` is the only job with Cloudflare credentials. It re-checks the staged files, the project, and
   the pull request before and after the upload.
6. `verify` makes anonymous requests to the new deployment URL with the caller's checks.
7. `comment` updates one marked bot comment, and only advertises a preview that was verified for the
   current head commit.

On `pull_request_target` (`closed` and `reopened`), `pages-preview-cleanup.yml` removes the preview of a
closed pull request and refreshes the comment. It never checks out or builds the pull request.

## Operator setup

These steps are manual and outside this repository. Nothing in the workflows creates them.

1. **Cloudflare Pages project.** Create one Direct Upload project, for example `<repo>-pr-previews`.
   Do not connect it to Git, and do not attach a custom domain. Previews live on `<hash>.<project>.pages.dev`.
2. **API token.** Create a token with **Account, Cloudflare Pages, Edit** and note the account ID.
   This permission is scoped to the whole account, not to one project. The token can edit every
   Pages project in that account. The workflows pin and validate the one approved project name, which
   protects against mistakes and drift but is not isolation. Use an account that holds nothing else
   you care about, or accept the wider blast radius knowingly.
3. **GitHub environment.** In the consuming repository, create an environment, for example
   `pages-preview`:
   - Deployment branches: the default branch only (a `workflow_run` run uses the default branch ref).
   - Secrets: `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`, stored in the environment only. Do
     not store them as repository or organization secrets.
   - No required reviewers: the publisher must run unattended.
4. **Build and publisher workflows** as shown below, with every action and tool version pinned.

The Cloudflare token is read by `wrangler-action` and by the helper scripts. The publisher keeps the
workspace empty and the staged site outside it, so the build has no way to place Wrangler configuration
or Functions next to the upload. `wrangler-action` is a third-party action that installs and runs
Wrangler with the token in its environment; its commit and the Wrangler version are pinned.

## Build workflow contract

The build workflow belongs to the caller and must:

- run on `pull_request`, with `permissions: contents: read` and no secrets,
- check out with `persist-credentials: false`,
- pin every action to a full commit SHA and every tool to an exact version,
- run on a GitHub-hosted runner,
- upload exactly one artifact named like the `artifact-name` input, with the site root files (such as
  `index.html`) at the top level of the archive,
- check out the pull request head commit (`github.event.pull_request.head.sha`), not the default merge
  commit: the publisher only advertises a preview whose build ran on the head commit it deploys,
- not restore caches that a privileged job could also read.

```yaml
---
name: Docs build
on:
  pull_request: # keep the default types (opened, synchronize, reopened): a reopen must rebuild
    paths: ["docs/**", "mkdocs.yml"]
permissions:
  contents: read
jobs:
  build:
    runs-on: ubuntu-24.04
    timeout-minutes: 15
    steps:
      - uses: actions/checkout@<sha> # vX.Y.Z
        with:
          # The exact pull request head, not the default merge commit.
          ref: ${{ github.event.pull_request.head.sha }}
          persist-credentials: false
      # Install pinned tooling and build the site into ./site.
      - uses: actions/upload-artifact@<sha> # vX.Y.Z
        with:
          name: docs-site
          path: site/
          if-no-files-found: error
          retention-days: 7
```

## Publisher caller

The workflow file must live on the default branch. `workflow_run` runs the default-branch version of it.

```yaml
---
name: Docs preview
on:
  workflow_run: # zizmor: ignore[dangerous-triggers] trusted code only; the artifact is treated as data
    workflows: ["Docs build"]
    types: [completed]
permissions: {}
jobs:
  preview:
    if: ${{ github.event.workflow_run.event == 'pull_request' }}
    uses: DevSecNinja/.github/.github/workflows/pages-preview-publish.yml@<sha> # vX.Y.Z
    permissions:
      actions: read
      contents: read
      pull-requests: write
    with:
      run-id: ${{ github.event.workflow_run.id }}
      run-attempt: ${{ github.event.workflow_run.run_attempt }}
      build-workflow-path: .github/workflows/docs-build.yml
      artifact-name: docs-site
      cloudflare-project-name: my-repo-pr-previews
      # renovate: datasource=npm depName=wrangler
      wrangler-version: "4.x.y"
      deployment-environment: pages-preview
      comment-title: Documentation preview
      verify-spec: |
        {"pages": [{"path": "/", "contains": ["<title>"], "check_assets": true}]}
```

The caller job needs `actions: read`, `contents: read` and `pull-requests: write`. A called workflow
cannot exceed the caller's permissions, and the jobs inside only take what they need (see the table
below). Do not give the caller `pages: write`, `id-token: write` or `deployments: write`: the workflows
neither need nor use them.

### Inputs

| Input                     | Required | Default                         | Meaning                                                                           |
| ------------------------- | -------- | ------------------------------- | --------------------------------------------------------------------------------- |
| `run-id`                  | yes      |                                 | `github.event.workflow_run.id`                                                    |
| `run-attempt`             | yes      |                                 | `github.event.workflow_run.run_attempt`                                           |
| `build-workflow-path`     | yes      |                                 | Path of the build workflow file; the run must belong to exactly this file         |
| `artifact-name`           | yes      |                                 | Name of the artifact that holds the site                                          |
| `cloudflare-project-name` | yes      |                                 | The one approved Direct Upload project; any other project is refused              |
| `wrangler-version`        | yes      |                                 | Exact Wrangler version (the caller owns it, ADR 0001)                             |
| `deployment-environment`  | yes      |                                 | Environment that holds the Cloudflare secrets                                     |
| `pull-request-number`     | no       | empty                           | Hint only; the pull request is always found through the API                       |
| `preview-comment-marker`  | no       | `<!-- pages-preview -->`        | First line of the comment; use a different marker per preview in one pull request |
| `comment-title`           | no       | `Preview`                       | Heading of the comment                                                            |
| `comment-author-login`    | no       | `github-actions[bot]`           | Only comments by this login are read or edited                                    |
| `skip-authors`            | no       | `renovate[bot],dependabot[bot]` | Authors and actors that get no preview                                            |
| `required-files`          | no       | `index.html`                    | Newline-separated files the site must contain                                     |
| `max-files`               | no       | `20000`                         | Most files in the site                                                            |
| `max-file-bytes`          | no       | `26214400`                      | Largest single file (25 MiB)                                                      |
| `max-total-bytes`         | no       | `524288000`                     | Largest unpacked site (500 MiB)                                                   |
| `max-artifact-bytes`      | no       | `262144000`                     | Largest artifact download (250 MiB)                                               |
| `verify-spec`             | no       | `{"pages":[{"path":"/"}]}`      | JSON checks that must pass before a ready comment                                 |

The secrets `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` are declared optional. Leave them unset:
the deploy job reads them from the deployment environment, and an environment secret wins over a passed
one.

### Outputs

| Output          | Value                                                                                                                 |
| --------------- | --------------------------------------------------------------------------------------------------------------------- |
| `result`        | `publish`, `build-failed`, `not-built`, `unavailable` or `skip`: what the build run turned out to be                  |
| `state`         | The [comment state](#the-comment) GitHub shows after this run, read back; `none` when nothing was reported or skipped |
| `comment-sha`   | Full SHA the comment describes; empty when it names none                                                              |
| `preview-url`   | Immutable `https://<hash>.<project>.pages.dev` URL; set only while the comment advertises this run's verified preview |
| `deployment-id` | Cloudflare deployment ID, when a deployment was made                                                                  |
| `head-sha`      | Full SHA of the pull request head that was built                                                                      |
| `pr-number`     | Pull request number, resolved through the API                                                                         |

`state` and `comment-sha` describe the comment as it is after this run, not what the run asked for. A newer
publisher or a close can change it, so an older run can report `pending` or `ready` for a newer commit and
then exports no `preview-url`.

### Job permissions

| Job       | Permissions                                              | Secrets    | Purpose                                     |
| --------- | -------------------------------------------------------- | ---------- | ------------------------------------------- |
| `resolve` | `actions: read`, `contents: read`, `pull-requests: read` | none       | Validate the run, pull request and artifact |
| `stage`   | `actions: read`, `contents: read`                        | none       | Download and safely extract the artifact    |
| `deploy`  | `contents: read`, `pull-requests: read`                  | Cloudflare | Upload to Cloudflare Pages and confirm      |
| `verify`  | `contents: read`                                         | none       | Anonymous checks of the live deployment     |
| `comment` | `contents: read`, `pull-requests: write`                 | none       | Create or update the bot comment            |

The `resolve` and `comment` jobs also read the pull request's issue events to find its latest close, which
GitHub documents as available with either `pull-requests` or `issues` read access. The first run in a
repository is the proof that the workflow token can read them.

## Cleanup caller

```yaml
---
name: Docs preview cleanup
on:
  pull_request_target: # zizmor: ignore[dangerous-triggers] metadata only; nothing from the pull request is checked out
    types: [closed, reopened]
permissions: {}
jobs:
  cleanup:
    uses: DevSecNinja/.github/.github/workflows/pages-preview-cleanup.yml@<sha> # vX.Y.Z
    permissions:
      contents: read
      pull-requests: write
    with:
      pull-request-number: ${{ github.event.pull_request.number }}
      action: ${{ github.event.action }}
      cloudflare-project-name: my-repo-pr-previews
      deployment-environment: pages-preview
      comment-title: Documentation preview
```

`pull_request_target` runs the default-branch workflow with a write-capable token, so the caller must not
check out, build or run anything from the pull request. This workflow does neither: it only reads the pull
request number and action, and the helper looks the rest up through the API.

| Input                                                             | Meaning                                            |
| ----------------------------------------------------------------- | -------------------------------------------------- |
| `pull-request-number`, `action`                                   | From the event; `action` is `closed` or `reopened` |
| `cloudflare-project-name`, `deployment-environment`               | Same values as the publisher                       |
| `preview-comment-marker`, `comment-title`, `comment-author-login` | Same values as the publisher                       |

Output `outcome`: `removed`, `reopened` (the pull request is open, so the preview was kept), `failed`, or
empty when `action` is not `closed`.

## What the publisher checks

**`resolve`** asks the GitHub API, and trusts nothing from the artifact:

- the event is `workflow_run` on the default branch, with the same run ID and attempt;
- the run belongs to exactly `build-workflow-path`, was triggered by `pull_request` in this repository
  (forks are build-only and get `skip`), and has completed;
- the run's own pull request list is only a hint: each listed pull request is looked up and must be open, in
  this repository, and at the run's head commit, and exactly one such pull request must remain (a stale
  entry that has since closed or moved on does not count). Without a usable list the pull requests
  containing the commit are searched instead;
- the author is not in `skip-authors`;
- exactly one unexpired artifact has the requested name, belongs to this run, repository and head commit,
  and carries a SHA-256 digest.

A successful build is `publish`; a failed or timed-out one is `build-failed`; a missing or expired artifact
is `unavailable`; a cancelled, skipped or otherwise unfinished build of the current head is `not-built`
(nothing is published, but an older commit's `ready` link is withdrawn and no comment is created); anything
else (an older attempt, a fork, a stale head, a closed pull request) is `skip`.

**`stage`** downloads the artifact and verifies its digest. The first request carries the token and the
redirect target gets no credentials. Extraction is bounded and rejects:

- absolute, backslash, `..` and control-character paths, duplicates, and case or Unicode collisions;
- symlinks, hardlinks, special files and encrypted entries;
- more files or bytes than the limits allow;
- deployment configuration at any depth: `_worker.js`, `_routes.json`, `_headers`, `_redirects`,
  `wrangler.toml|json|jsonc`, `.assetsignore`, `.git`, `node_modules`, `.env*`, `.dev.vars*`, and executable
  files under a top-level `functions/` directory.

The site is staged with a manifest of file sizes and SHA-256 hashes, and `deploy` re-checks the tree
against it before uploading. `stage` fails when the compact manifest would exceed 16 MiB (for example, 20000
files with very long paths), because `deploy` refuses a larger one. The staged tree travels between jobs as an artifact named
`pages-preview-staged-<project>-<source artifact ID>` and is downloaded by its exact artifact ID, so the deploy
job cannot pick up a different artifact. Call the publisher once per project and build run: a second call for
the same project and artifact in one workflow run fails closed at staging because that artifact name is
already taken.

**`deploy`** pins the project (name, Direct Upload with no Git source, `pages.dev` domains only), re-checks
that the pull request is still open and at the same head commit, uploads the staged site, then asks the
Cloudflare API for the deployment instead of trusting the action output. If the pull request closed in the
meantime, its previews are deleted and checked again; the comment says they were removed only when that
check found none left, and otherwise reports `cleanup-failed` and the run fails. If the head commit moved
on, the deployment is kept but never advertised, and the newer build publishes its own. The deployment URL
must be the immutable `https://<hash>.<project>.pages.dev` form.

The upload carries `--commit-dirty=false` and the full commit SHA, and the job holds no Git credentials or
workspace files, so Wrangler finds no Functions, configuration or lockfile to read.

**`verify`** requests the new deployment anonymously with the caller's `verify-spec`.

### `verify-spec`

A JSON object. Unknown keys are rejected.

| Key              | Default | Meaning                                               |
| ---------------- | ------- | ----------------------------------------------------- |
| `pages`          |         | 1 to 50 page checks (required)                        |
| `retries`        | 6       | Attempts per page while the edge catches up (1 to 20) |
| `retry_delay`    | 5       | Seconds between attempts (0 to 30)                    |
| `timeout`        | 20      | Seconds per request, body included (1 to 60)          |
| `max_body_bytes` | 5 MiB   | Largest body read (1 KiB to 20 MiB)                   |
| `max_assets`     | 500     | Most referenced assets checked (1 to 2000)            |

Each page takes:

| Key            | Meaning                                                                                                      |
| -------------- | ------------------------------------------------------------------------------------------------------------ |
| `path`         | Required; starts with `/`, no spaces or fragment                                                             |
| `status`       | Expected status, default `200`                                                                               |
| `content_type` | Substring the `Content-Type` must contain                                                                    |
| `contains`     | Strings that must appear in the body                                                                         |
| `not_contains` | Strings that must not appear                                                                                 |
| `matches`      | `[{"pattern": "...", "min": 1, "max": 38}]`: regular expression counts                                       |
| `links`        | Same-origin paths that must resolve                                                                          |
| `check_assets` | `true` also fetches the same-origin stylesheets, scripts and images (`src` and `srcset`) the page references |
| `json`         | `[{"path": "a.b", "equals": ...}]` for JSON documents                                                        |

The placeholders `{sha}`, `{short_sha}` and `{pr}` are replaced in every string, including a JSON check's
`path` and strings nested in its `equals` list or object, which lets a caller assert that a page names the
exact commit it was built from (for example `builds.{pr}.sha` equal to `{sha}`). Redirects off the preview
origin fail the check. Relative links and assets resolve against the
page's first `<base href>` when it has one, even an empty one. `srcset` is split the way HTML does it, so a
comma inside a `data:` URL is not a separator. A `data:` or `javascript:` base URL is ignored, as the HTML
standard says. The per-request timeout is a deadline for the whole
attempt, headers and body included: a watchdog closes the connection when it passes, even while a read is
blocked on a stalled sender or a TLS handshake never completes. Establishing the connection never waits longer
than what is left of the attempt, and the TLS socket joins the watchdog before its handshake starts. A body shorter
than its declared length counts as a network error and is retried.

## The comment

One comment per pull request and marker holds the preview. The helper:

- reads every page of the comment list and edits only comments of type Bot written by `comment-author-login`
  that start with the marker; user-written lookalikes are ignored, and when several owned comments exist a
  warning is logged and the oldest is updated;
- re-checks that the pull request is open and still at the same head commit immediately before writing;
- only creates a comment for a verified `ready` preview, and only edits an existing one for other states.
  `not-built` also never replaces a verified preview of the same commit, so it only withdraws a link that
  no longer describes the pull request;
- records the full source SHA, the build link and the immutable preview URL.

| State            | Meaning                                                                               |
| ---------------- | ------------------------------------------------------------------------------------- |
| `ready`          | Deployed, verified, and the head commit is still current                              |
| `pending`        | A newer commit arrived or the pull request reopened; its preview is being built       |
| `build-failed`   | The build did not succeed, so no preview exists for this commit                       |
| `not-built`      | The build was cancelled or skipped, so no finished build exists for this commit       |
| `failed`         | The build succeeded but the publish or verification did not                           |
| `unavailable`    | The artifact was missing, expired or not eligible                                     |
| `closed`         | The pull request is closed, so no preview is advertised; removal is not claimed       |
| `removed`        | The pull request is closed and a cleanup verified that no preview deployment remains  |
| `cleanup-failed` | The pull request is closed but removal failed or could not be verified; the run fails |

An old preview is never advertised as current: when a newer head commit or a closed pull request is
detected, the comment is rewritten with the matching state and no URL. Only a verified cleanup writes
`removed` or `cleanup-failed`, and a publisher that merely sees the closed pull request writes `closed`
without replacing either of them. A `removed` comment records the close mark of the close it settled, and a
`cleanup-failed` that arrives late for that same close (for example from a delayed publisher run) does not
replace it. The late run still fails, and a failure for a later close is reported as usual.

A reopen replaces a `closed`, `removed` or `cleanup-failed` comment with `pending`, and so it does a
comment for another commit or a `ready` comment from before the pull request's latest close. The head SHA
alone cannot tell whether a preview survived, because a deployment from before the close can share it and
a cleanup may have deleted it. Every result for a commit (`ready`, `build-failed`, `not-built`, `failed`
and `unavailable`) therefore carries the pull request's close mark: the id of its newest `closed` event,
which the resolve job reads before anything is deployed, and a `ready` comment records it in its metadata
line. A publisher writes a result only while that mark is still current, and checks again right after
writing. The check before the write keeps a result from before a close out of the comment. A close that slips
in between the two checks can show a stale link for a moment, and the second check withdraws it. A failure from
before a close and reopen never replaces what a newer publisher wrote. A delayed reopen job
never erases a `ready` comment published after the reopen, which carries the current mark. The build a
reopen triggers publishes a fresh preview. The workflow's `pull_request` trigger needs `reopened` for that.
When a cleanup finishes after the pull request reopened, the comment is also withdrawn to `pending` if it
advertises one of the exact deployment URLs that cleanup deleted.

## Ordering and retries

- The deployment and the removal share the concurrency group
  `pages-preview-<project>-pr-<number>`, and the comment jobs share
  `pages-preview-comment-<project>-pr-<number>`. All of them set `cancel-in-progress: false`, so nothing
  is cancelled midway through a deployment, and `queue: max`, so waiting jobs line up (GitHub allows up
  to 100 pending per group) instead of a newer pending job replacing an older one. That matters because a
  removal or a comment write must never be dropped. Every job still re-checks the pull request and its head
  commit, so a late job from an older run cannot publish stale data.
- Groups are set on jobs, not on the workflow, because workflow-level concurrency in a called workflow
  cannot see the pull request number.
- Cloudflare list calls follow `result_info.total_pages`. Deleting the latest deployment of a branch needs
  `?force=true`, which the helper sets, and it lists again afterwards to prove the deployments are gone.

## Cleanup

A closed pull request removes every preview deployment of its exact branch name (`pr-<number>`) in the
approved project, checks the list again, and probes that the immutable URLs no longer answer. Other pull
requests, other branches and production are not touched. The cleanup reads the pull request state first, so a
reopened pull request keeps its previews. Its closed-pull-request comment returns to `pending` until the
next build publishes it. A cleanup that cannot delete every deployment, still lists one afterwards, or cannot
read the final listing to prove removal fails the run and writes `cleanup-failed`. The URLs it did delete
are still reported in `removed-urls`, so a comment that advertised one of them after a reopen is withdrawn.

The Cloudflare API behaviour for deleting deployments could not be exercised against a real account while
writing this. The helper reports an error instead of assuming success. Verify the first real removal.

The `delete-preview-deployments.sh` script used by `pages.yml` is unchanged and still does not paginate.

## Limits and non-goals

- Static files only. No Functions, Workers, `_worker.js`, redirect or header override files, or Wrangler
  configuration from the pull request are accepted; they are rejected, not stripped silently.
- Cloudflare Pages Free limits apply: 20,000 files and 25 MiB per file. Check the current
  [Pages limits](https://developers.cloudflare.com/pages/platform/limits/).
- No DNS, custom domain, paid-service or production changes. Production stays where it is.
- Same-repository pull requests only. Fork pull requests build but get no preview.
- Previews are public `pages.dev` URLs. Do not put private content in the built site.
- The preview origin executes the site's JavaScript in a visitor's browser. That origin never receives a
  publisher credential, and the verify job uses anonymous requests only.

## Tests

- `tests/pages-preview.py` exercises the helpers against a local stand-in for GitHub, Cloudflare and the
  preview site: wrong run, attempt, artifact, head and pull request, forged markers, hostile archives,
  expired artifacts, races between commits and closes, retries, pagination and failure handling.
- `tests/pages-preview-workflow-contract.py` pins permissions, secrets, checkout, concurrency, pins and
  wiring of the two workflows.
- `.github/actionlint.yaml` covers both workflows for `job.workflow_*`, like the other reusable workflows.

Run them with `mise run test`, or individually with `python3 tests/pages-preview.py` and
`uv run --script tests/pages-preview-workflow-contract.py`.
