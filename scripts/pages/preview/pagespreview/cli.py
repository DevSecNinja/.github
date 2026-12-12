"""Command line of the preview helpers: one subcommand per workflow step.

Every input is an environment variable. Outputs go to GITHUB_OUTPUT.
"""

from __future__ import annotations

import os
import re
import sys
from typing import Any, Callable

from . import archive, cloudflare, comment, resolve, verify
from .gh import GitHub
from .util import (
    DIGEST_RE,
    REPO_RE,
    SHA_RE,
    PreviewError,
    env,
    env_int,
    error,
    notice,
    require_match,
    set_output,
    warning,
)

GITHUB_API_DEFAULT = "https://api.github.com"


def positive_int(name: str) -> int:
    value = env(name, required=True)
    if not re.fullmatch(r"[1-9][0-9]{0,17}", value):
        raise PreviewError(f"{name} must be a positive integer")
    return int(value)


def repository() -> str:
    return require_match(REPO_RE, env("GITHUB_REPOSITORY", required=True), "repository")


def source_from_env() -> dict[str, Any]:
    """The identity the resolve job established, which the staged manifest has to repeat."""
    return {
        "repository": repository(),
        "run_id": positive_int("RUN_ID"),
        "run_attempt": positive_int("RUN_ATTEMPT"),
        "artifact_id": positive_int("ARTIFACT_ID"),
        "artifact_digest": require_match(DIGEST_RE, env("ARTIFACT_DIGEST", required=True), "artifact digest"),
        "head_sha": require_match(SHA_RE, env("HEAD_SHA", required=True), "head commit"),
        "pr_number": positive_int("PR_NUMBER"),
    }


def comment_config() -> comment.CommentConfig:
    return comment.CommentConfig(
        env("PREVIEW_COMMENT_MARKER", required=True),
        env("COMMENT_AUTHOR_LOGIN", "github-actions[bot]"),
        env("COMMENT_TITLE", "Preview"),
    )


def publish_url() -> str:
    server = env("GITHUB_SERVER_URL", "https://github.com").rstrip("/")
    return f"{server}/{repository()}/actions/runs/{positive_int('GITHUB_RUN_ID')}"


# Commands ----------------------------------------------------------------


def cmd_resolve() -> None:
    cfg = resolve.ResolveConfig.from_env()
    outputs = resolve.resolve(GitHub.from_env(), cfg)
    for key, value in outputs.items():
        set_output(key, value)
    notice(
        f"Resolved the build run: {outputs['result']}" + (f" ({outputs['reason']})" if outputs.get("reason") else "")
    )


def cmd_stage() -> None:
    source = source_from_env()
    limits = archive.Limits.from_env()
    stage_dir = env("STAGE_DIR", required=True)
    download_dir = os.path.join(env("RUNNER_TEMP", required=True), "preview-download")
    os.makedirs(download_dir, exist_ok=True)
    zip_path = os.path.join(download_dir, "artifact.zip")
    size = env_int("ARTIFACT_SIZE", 0, 1, 4 * 1024**3)
    archive.download_artifact(
        env("GITHUB_API_URL", GITHUB_API_DEFAULT),
        env("GITHUB_TOKEN", required=True),
        source["repository"],
        source["artifact_id"],
        zip_path,
        source["artifact_digest"],
        size,
    )
    entries = archive.extract(zip_path, os.path.join(stage_dir, "site"), limits)
    archive.write_manifest(stage_dir, entries, source)
    os.remove(zip_path)
    notice(f"Staged {len(entries)} files ({sum(entry['size'] for entry in entries)} bytes).")


def remove_previews(
    client: cloudflare.Cloudflare, project: cloudflare.Project, pr_number: int
) -> tuple[bool, list[str]]:
    """Delete every preview of the pull request's branch. True only when it was verified that none remain."""
    summary = client.cleanup_branch(project, pr_number)
    cloudflare.probe_gone(summary["urls"])
    clean = summary["verified"] and not summary["failed"] and not summary["remaining"]
    if not clean:
        error(
            f"{summary['failed']} deletion(s) failed and {summary['remaining']} deployment(s) remain for pr-{pr_number}"
            + ("" if summary["verified"] else "; the final listing could not be read, so removal is unverified")
        )
    return clean, summary["urls"]


def cmd_preflight() -> None:
    """Deploy job gate: staged tree, pinned project and pull request must all still be right."""
    source = source_from_env()
    manifest = archive.check_stage(env("STAGE_DIR", required=True), archive.Limits.from_env(), source)
    client = cloudflare.Cloudflare.from_env()
    project = client.check_project(source["pr_number"])
    set_output("subdomain", project.subdomain)
    set_output("file-count", manifest["file_count"])
    status, _head = comment.pr_status(GitHub.from_env(), source["repository"], source["pr_number"], source["head_sha"])
    if status == "open":
        set_output("proceed", "true")
        return
    set_output("proceed", "false")
    if status == "closed":
        notice("The pull request closed before deployment; removing any preview of it instead.")
        clean, _urls = remove_previews(client, project, source["pr_number"])
        set_output("outcome", "closed" if clean else "cleanup-failed")
    else:
        notice("The pull request head moved on before deployment; a newer build will publish.")
        set_output("outcome", "superseded")


def cmd_confirm() -> None:
    """After wrangler: find the deployment through the API and settle races with the pull request."""
    proceed = env("PREFLIGHT_PROCEED")
    if proceed != "true":
        if proceed != "false":
            raise PreviewError("PREFLIGHT_PROCEED must be true or false")
        notice("The preflight did not allow a deployment, so there is nothing to confirm.")
        return
    source = source_from_env()
    client = cloudflare.Cloudflare.from_env()
    project = client.check_project(source["pr_number"])
    hint = env("DEPLOYMENT_URL_HINT")
    if hint and not re.fullmatch(rf"https://[0-9a-f]{{8}}\.{re.escape(project.subdomain)}/?", hint):
        warning("Ignoring the deployment URL reported by wrangler because it has an unexpected form.")
        hint = ""
    deployment = client.confirm_deployment(project, source["pr_number"], source["head_sha"], hint)
    status, _head = comment.pr_status(GitHub.from_env(), source["repository"], source["pr_number"], source["head_sha"])
    if status == "closed":
        clean, _urls = remove_previews(client, project, source["pr_number"])
        set_output("outcome", "closed" if clean else "cleanup-failed")
        return
    if status == "moved":
        notice("The pull request head moved on during deployment; this preview is not advertised.")
        set_output("outcome", "superseded")
        return
    set_output("outcome", "deployed")
    set_output("deployment-id", deployment["id"])
    set_output("deployment-url", deployment["url"])
    notice(f"Preview deployment {deployment['id']} is live for commit {source['head_sha'][:7]}.")


def cmd_verify() -> None:
    sha = require_match(SHA_RE, env("HEAD_SHA", required=True), "head commit")
    pr_number = str(positive_int("PR_NUMBER"))
    spec = verify.load_spec(env("VERIFY_SPEC", '{"pages":[{"path":"/"}]}'), sha, pr_number)
    verify.verify(env("PREVIEW_URL", required=True).rstrip("/"), spec)


def report_comment(
    client: GitHub, repo: str, number: int, cfg: comment.CommentConfig, sha: str, preview_url: str
) -> None:
    """Export the comment as GitHub shows it now, not what this run asked for.

    A newer publisher or a close may have changed it after this run's write, so the URL is
    exported only while the comment still advertises this run's commit and preview.
    """
    state, shown_sha, shown_url = comment.snapshot(client, repo, number, cfg)
    set_output("state", state)
    set_output("comment-sha", shown_sha)
    if state == "ready" and shown_sha == sha and shown_url == preview_url.rstrip("/"):
        set_output("preview-url", shown_url)


def cmd_comment() -> None:
    client = GitHub.from_env()
    repo = repository()
    number = positive_int("PR_NUMBER")
    sha = require_match(SHA_RE, env("HEAD_SHA", required=True), "head commit")
    preview_url = env("PREVIEW_URL")
    results = {
        "resolve": env("RESOLVE_RESULT"),
        "stage": env("STAGE_RESULT"),
        "deploy": env("DEPLOY_RESULT"),
        "verify": env("VERIFY_RESULT"),
    }
    outcome = env("DEPLOY_OUTCOME")
    cfg = comment_config()
    build_url, own_url = env("BUILD_URL"), publish_url()
    published = results["resolve"] == "publish" and results["deploy"] == "success"
    if published and outcome == "cleanup-failed":
        comment.settle_cleanup_failed(client, repo, number, cfg, build_url, own_url)
        report_comment(client, repo, number, cfg, sha, preview_url)
        raise PreviewError("the pull request closed and its preview deployments could not all be removed")
    if published and outcome in ("closed", "superseded"):
        comment.settle_skipped(client, repo, number, cfg, sha, build_url, own_url, cleaned=outcome == "closed")
        report_comment(client, repo, number, cfg, sha, preview_url)
        return
    state = comment.derive_state(results, preview_url)
    if state is None:
        notice("Nothing to write to the pull request comment for this run.")
        set_output("state", "none")
        return
    comment.update_comment(
        client, repo, number, cfg, state, sha, preview_url, build_url, own_url, close_mark=env("CLOSE_MARK")
    )
    report_comment(client, repo, number, cfg, sha, preview_url)
    if state in ("failed", "unavailable"):
        raise PreviewError(f"the preview was not published ({state})")


def cmd_cleanup() -> None:
    """Delete every preview deployment of one closed pull request and verify that none remain."""
    repo = repository()
    number = positive_int("PR_NUMBER")
    pull = GitHub.from_env().pull_request(repo, number)
    if pull.get("number") != number:
        raise PreviewError("the pull request lookup returned a different pull request")
    if pull.get("state") == "open":
        notice("The pull request is open again; its preview is kept.")
        set_output("outcome", "reopened")
        return
    client = cloudflare.Cloudflare.from_env()
    project = client.check_project(number)
    clean, urls = remove_previews(client, project, number)
    # Lets the comment job retract a ready comment that advertises one of these deployments.
    set_output("removed-urls", " ".join(comment.parse_removed_urls(" ".join(urls))))
    set_output("outcome", "removed" if clean else "failed")
    if not clean:
        raise PreviewError(f"not every preview deployment of pr-{number} could be removed")


def cmd_finalize_comment() -> None:
    client = GitHub.from_env()
    repo = repository()
    number = positive_int("PR_NUMBER")
    action = env("CLEANUP_ACTION", required=True)
    cfg = comment_config()
    own_url = publish_url()
    if action == "reopened":
        comment.reopen_comment(client, repo, number, cfg, own_url)
        return
    if action != "closed":
        raise PreviewError("the cleanup action must be closed or reopened")
    result, outcome = env("CLEANUP_RESULT"), env("CLEANUP_OUTCOME")
    if result == "success" and outcome == "removed":
        state = "removed"
    elif result in ("failure", "timed_out") or outcome == "failed":
        state = "cleanup-failed"
    else:
        notice("The preview was not removed in this run, so the comment is left alone.")
        return
    written, _effective = comment.update_comment(client, repo, number, cfg, state, "", "", "", own_url)
    removed = comment.parse_removed_urls(env("CLEANUP_REMOVED_URLS"))
    if written == "skipped" and removed:
        comment.retract_removed(client, repo, number, cfg, removed, own_url)


COMMANDS: dict[str, Callable[[], None]] = {
    "resolve": cmd_resolve,
    "stage": cmd_stage,
    "preflight": cmd_preflight,
    "confirm": cmd_confirm,
    "verify": cmd_verify,
    "comment": cmd_comment,
    "cleanup": cmd_cleanup,
    "finalize-comment": cmd_finalize_comment,
}


def main(argv: list[str]) -> int:
    if len(argv) != 1 or argv[0] not in COMMANDS:
        print("usage: main.py {" + "|".join(COMMANDS) + "}", file=sys.stderr)
        return 2
    try:
        COMMANDS[argv[0]]()
    except PreviewError as exc:
        error(str(exc))
        return 1
    return 0
