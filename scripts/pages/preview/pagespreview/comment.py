"""The one bot-owned pull request comment that advertises (or withdraws) a preview.

A comment is owned only when its author is the expected bot account and its
first line is exactly the marker. Anything else that merely mentions or copies
the marker is ignored. Only validated values reach the body: the preview URL,
the full commit SHA, run links and a fixed set of messages.
"""

from __future__ import annotations

import re
from typing import Any

from .gh import GitHub
from .util import (
    LOGIN_RE,
    MARKER_RE,
    SHA_RE,
    TITLE_RE,
    PreviewError,
    notice,
    require_match,
    safe,
    warning,
)

READY_URL_RE = re.compile(r"^https://[0-9a-f]{8}\.[a-z0-9][a-z0-9-]{0,62}\.pages\.dev$")
RUN_URL_RE = re.compile(
    r"^https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/actions/runs/[0-9]+(?:/attempts/[0-9]+)?$"
)
META_RE = re.compile(r"^<!-- preview-meta sha=([0-9a-f]{40}|none) state=([a-z-]{1,20}) -->$")

STATES = ("ready", "pending", "build-failed", "failed", "unavailable", "closed", "cleanup-failed")
# Only a finished, verified preview may start a comment; every other state only updates one.
CREATE_STATES = ("ready",)

MESSAGES = {
    "pending": "A preview for the latest commit is being built. No earlier preview is advertised in the meantime.",
    "build-failed": "The build for this commit failed, so there is no preview to show.",
    "failed": "A preview could not be published for this commit. The publishing run has the details.",
    "unavailable": "The build artifact for this commit is missing or has expired. Re-run the build to get a preview.",
    "closed": "This pull request is closed and its preview deployment was removed.",
    "cleanup-failed": "This pull request is closed, but removing its preview deployment did not complete. The cleanup run has the details.",
}


def build_body(
    marker: str,
    title: str,
    state: str,
    sha: str = "",
    preview_url: str = "",
    build_url: str = "",
    publish_url: str = "",
) -> str:
    require_match(MARKER_RE, marker, "preview-comment-marker")
    require_match(TITLE_RE, title, "comment-title")
    if state not in STATES:
        raise PreviewError(f"unknown comment state {safe(state)}")
    if sha:
        require_match(SHA_RE, sha, "commit SHA")
    lines = [marker, f"<!-- preview-meta sha={sha or 'none'} state={state} -->", f"### {title}", ""]
    commit = f"`{sha}`" if sha else "the latest commit"
    if state == "ready":
        if not sha:
            raise PreviewError("a ready comment needs the commit SHA")
        require_match(READY_URL_RE, preview_url, "preview URL")
        lines += [
            f"**Preview ready:** {preview_url}",
            "",
            f"Built from commit {commit}. The link is permanent for this commit and is removed when the pull request closes.",
        ]
    else:
        lines.append(MESSAGES[state])
        if sha and state in ("build-failed", "failed", "unavailable"):
            lines += ["", f"Commit: {commit}"]
    links = []
    if build_url:
        links.append(f"[build run]({require_match(RUN_URL_RE, build_url, 'build run URL')})")
    if publish_url:
        links.append(f"[publishing run]({require_match(RUN_URL_RE, publish_url, 'publishing run URL')})")
    if links:
        lines += ["", "Runs: " + ", ".join(links)]
    return "\n".join(lines) + "\n"


def parse_meta(body: str) -> tuple[str, str]:
    """(sha, state) of an owned comment's metadata line, or empty strings."""
    lines = body.split("\n", 2)
    if len(lines) > 1:
        found = META_RE.fullmatch(lines[1].rstrip("\r"))
        if found:
            return found.group(1), found.group(2)
    return "", ""


class CommentConfig:
    def __init__(self, marker: str, author: str, title: str):
        self.marker = require_match(MARKER_RE, marker, "preview-comment-marker")
        self.author = require_match(LOGIN_RE, author, "comment-author-login").lower()
        self.title = require_match(TITLE_RE, title, "comment-title")


def is_owned(comment: dict[str, Any], cfg: CommentConfig) -> bool:
    user = comment.get("user") or {}
    body = str(comment.get("body") or "")
    return (
        str(user.get("login") or "").lower() == cfg.author
        and user.get("type") == "Bot"
        and body.split("\n", 1)[0].rstrip("\r") == cfg.marker
    )


def owned_comments(gh: GitHub, repo: str, number: int, cfg: CommentConfig) -> list[dict[str, Any]]:
    found = [item for item in gh.comments(repo, number) if is_owned(item, cfg)]
    return sorted(found, key=lambda item: (str(item.get("created_at") or ""), int(item.get("id") or 0)))


def pr_status(gh: GitHub, repo: str, number: int, sha: str) -> tuple[str, str]:
    """('open'|'moved'|'closed', current head sha) for the pull request."""
    pull = gh.pull_request(repo, number)
    head_sha = str((pull.get("head") or {}).get("sha") or "")
    if pull.get("state") != "open":
        return "closed", head_sha
    if sha and head_sha != sha:
        return "moved", head_sha
    return "open", head_sha


def upsert(gh: GitHub, repo: str, number: int, cfg: CommentConfig, body: str, create: bool) -> str:
    """'created', 'updated', 'unchanged' or 'skipped'."""
    owned = owned_comments(gh, repo, number, cfg)
    if len(owned) > 1:
        warning(f"Found {len(owned)} bot-owned preview comments; updating the oldest.")
    if owned:
        target = owned[0]
        if target.get("body") == body:
            return "unchanged"
        gh.send("PATCH", f"/repos/{repo}/issues/comments/{int(target['id'])}", {"body": body})
        return "updated"
    if not create:
        return "skipped"
    gh.send("POST", f"/repos/{repo}/issues/{number}/comments", {"body": body})
    return "created"


def update_comment(
    gh: GitHub,
    repo: str,
    number: int,
    cfg: CommentConfig,
    state: str,
    sha: str,
    preview_url: str = "",
    build_url: str = "",
    publish_url: str = "",
) -> str:
    """Write one state for the commit `sha`, re-checking the pull request before and after.

    A publisher for a commit that is no longer the head never advertises its
    result. It only withdraws an older advertised preview so the comment does
    not claim a stale build is current.
    """
    tracks_commit = state in ("ready", "failed", "build-failed", "unavailable")
    status, head_sha = pr_status(gh, repo, number, sha if tracks_commit else "")
    if state in ("closed", "cleanup-failed"):
        if status != "closed":
            notice("The pull request is open again; the closed comment was not written.")
            return "skipped"
    elif status == "closed":
        return write_final(gh, repo, number, cfg, "closed", "", build_url, publish_url, create=False, reason="closed")
    elif status == "moved":
        return withdraw_stale(gh, repo, number, cfg, head_sha, build_url, publish_url)
    elif state == "pending" and not SHA_RE.fullmatch(sha):
        sha = head_sha
    body = build_body(cfg.marker, cfg.title, state, sha, preview_url, build_url, publish_url)
    outcome = upsert(gh, repo, number, cfg, body, create=state in CREATE_STATES)
    notice(f"Preview comment for pull request #{number}: {outcome} ({state}).")
    if tracks_commit:
        again, newer = pr_status(gh, repo, number, sha)
        if again == "closed":
            return write_final(
                gh, repo, number, cfg, "closed", "", build_url, publish_url, create=False, reason="closed"
            )
        if again == "moved":
            return withdraw_stale(gh, repo, number, cfg, newer, build_url, publish_url)
    return outcome


def write_final(
    gh: GitHub,
    repo: str,
    number: int,
    cfg: CommentConfig,
    state: str,
    sha: str,
    build_url: str,
    publish_url: str,
    create: bool,
    reason: str,
) -> str:
    body = build_body(cfg.marker, cfg.title, state, sha, "", build_url, publish_url)
    outcome = upsert(gh, repo, number, cfg, body, create)
    notice(f"Preview comment for pull request #{number}: {outcome} ({state}, {reason}).")
    return outcome


def withdraw_stale(
    gh: GitHub, repo: str, number: int, cfg: CommentConfig, head_sha: str, build_url: str, publish_url: str
) -> str:
    """Replace a comment that advertises another commit with a pending note for the current head."""
    owned = owned_comments(gh, repo, number, cfg)
    if not owned:
        return "skipped"
    advertised, _state = parse_meta(str(owned[0].get("body") or ""))
    if advertised == head_sha:
        notice("A newer publisher already wrote the comment for the current head.")
        return "unchanged"
    body = build_body(cfg.marker, cfg.title, "pending", head_sha, "", "", publish_url)
    outcome = upsert(gh, repo, number, cfg, body, create=False)
    notice(f"The head moved on; the preview comment now says a newer build is pending ({outcome}).")
    return outcome


def settle_skipped(
    gh: GitHub, repo: str, number: int, cfg: CommentConfig, sha: str, build_url: str, publish_url: str
) -> str:
    """A run that published nothing because the pull request changed: keep the comment honest."""
    status, head_sha = pr_status(gh, repo, number, sha)
    if status == "closed":
        return write_final(gh, repo, number, cfg, "closed", "", build_url, publish_url, create=False, reason="closed")
    if status == "moved":
        return withdraw_stale(gh, repo, number, cfg, head_sha, build_url, publish_url)
    return "unchanged"


def derive_state(results: dict[str, str], preview_url: str) -> str | None:
    """Map the publisher's job results to a comment state; None means write nothing."""
    resolved = results.get("resolve", "")
    if resolved in ("build-failed", "unavailable"):
        return resolved
    if resolved != "publish":
        return None
    jobs = [results.get(name, "") for name in ("stage", "deploy", "verify")]
    if "cancelled" in jobs:
        return None
    if all(item == "success" for item in jobs) and preview_url:
        return "ready"
    return "failed"
