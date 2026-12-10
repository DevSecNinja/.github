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

STATES = ("ready", "pending", "build-failed", "failed", "unavailable", "closed", "removed", "cleanup-failed")
# Only a finished, verified preview may start a comment; every other state only updates one.
CREATE_STATES = ("ready",)
# `closed` only says that no preview is advertised. Only a verified cleanup writes `removed`
# or `cleanup-failed`, and a publisher that merely observes the closed pull request never
# replaces those two.
CLOSED_STATES = ("closed", "removed", "cleanup-failed")
CLEANUP_RESULT_STATES = ("removed", "cleanup-failed")
# What a cleanup run reports to the comment job; a hostile value never reaches a comment.
REMOVED_URL_RE = re.compile(r"^https://[A-Za-z0-9][A-Za-z0-9.-]{0,200}\.pages\.dev$")
READY_LINE_RE = re.compile(r"^\*\*Preview ready:\*\* (\S+)$", re.MULTILINE)

MESSAGES = {
    "pending": "A preview for the latest commit is being built. No earlier preview is advertised in the meantime.",
    "build-failed": "The build for this commit failed, so there is no preview to show.",
    "failed": "A preview could not be published for this commit. The publishing run has the details.",
    "unavailable": "The build artifact for this commit is missing or has expired. Re-run the build to get a preview.",
    "closed": "This pull request is closed, so no preview is advertised for it.",
    "removed": "This pull request is closed and its preview deployment was removed.",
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


def parse_ready_url(body: str) -> str:
    """The preview URL an owned comment advertises, or an empty string."""
    found = READY_LINE_RE.search(body)
    if found and READY_URL_RE.fullmatch(found.group(1)):
        return found.group(1)
    return ""


def parse_removed_urls(raw: str) -> list[str]:
    """Validated, normalized URLs from a cleanup run's whitespace-separated list."""
    urls = []
    for item in raw.split()[:200]:
        url = item.rstrip("/")
        if REMOVED_URL_RE.fullmatch(url) and url not in urls:
            urls.append(url)
    return urls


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


def stored_state(gh: GitHub, repo: str, number: int, cfg: CommentConfig) -> str:
    """The state of the owned comment that an update would replace, or an empty string."""
    owned = owned_comments(gh, repo, number, cfg)
    return parse_meta(str(owned[0].get("body") or ""))[1] if owned else ""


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
) -> tuple[str, str]:
    """Write one state for the commit `sha`, re-checking the pull request before and after.

    Returns (action, effective state): the state the comment ended up in because of this
    call, which differs from `state` when the pull request closed or the head moved on.
    A publisher for a commit that is no longer the head never advertises its result. It
    only withdraws an older advertised preview so the comment does not claim a stale build
    is current. The effective state is `superseded` then, and `none` when nothing was written.
    """
    tracks_commit = state in ("ready", "failed", "build-failed", "unavailable")
    status, head_sha = pr_status(gh, repo, number, sha if tracks_commit else "")
    if state in CLOSED_STATES:
        if status != "closed":
            notice("The pull request is open again; the closed comment was not written.")
            return "skipped", "none"
    elif status == "closed":
        return write_closed(gh, repo, number, cfg, "closed", build_url, publish_url), "closed"
    elif status == "moved":
        return withdraw_stale(gh, repo, number, cfg, head_sha, build_url, publish_url), "superseded"
    elif state == "pending" and not SHA_RE.fullmatch(sha):
        sha = head_sha
    if state == "closed" and stored_state(gh, repo, number, cfg) in CLEANUP_RESULT_STATES:
        notice("The comment already reports the cleanup result; it was left as it is.")
        return "unchanged", "closed"
    body = build_body(cfg.marker, cfg.title, state, sha, preview_url, build_url, publish_url)
    outcome = upsert(gh, repo, number, cfg, body, create=state in CREATE_STATES)
    notice(f"Preview comment for pull request #{number}: {outcome} ({state}).")
    if tracks_commit:
        again, newer = pr_status(gh, repo, number, sha)
        if again == "closed":
            return write_closed(gh, repo, number, cfg, "closed", build_url, publish_url), "closed"
        if again == "moved":
            return withdraw_stale(gh, repo, number, cfg, newer, build_url, publish_url), "superseded"
    return outcome, state if outcome != "skipped" else "none"


def write_closed(
    gh: GitHub, repo: str, number: int, cfg: CommentConfig, state: str, build_url: str, publish_url: str
) -> str:
    """Record a closed pull request. `removed` is only for a verified cleanup, never inferred here."""
    if state == "closed" and stored_state(gh, repo, number, cfg) in CLEANUP_RESULT_STATES:
        notice("The comment already reports the cleanup result; it was left as it is.")
        return "unchanged"
    body = build_body(cfg.marker, cfg.title, state, "", "", build_url, publish_url)
    outcome = upsert(gh, repo, number, cfg, body, create=False)
    notice(f"Preview comment for pull request #{number}: {outcome} ({state}).")
    return outcome


def reopen_comment(gh: GitHub, repo: str, number: int, cfg: CommentConfig, publish_url: str) -> tuple[str, str]:
    """After a reopen: replace a closed-pull-request note with a pending one, nothing else.

    A comment in any other state was written by a publisher after the pull request closed
    (the comment jobs of one pull request run one at a time), so it is newer than this
    reopen and stays. The head SHA alone cannot tell, because a deployment from before the
    close can share it.
    """
    status, head_sha = pr_status(gh, repo, number, "")
    if status != "open":
        notice("The pull request is closed again; the reopen comment was not written.")
        return "skipped", "none"
    current = stored_state(gh, repo, number, cfg)
    if current not in CLOSED_STATES:
        notice("A publisher already updated the comment after the pull request closed; it was left as it is.")
        return "unchanged", "none"
    body = build_body(cfg.marker, cfg.title, "pending", head_sha, "", "", publish_url)
    outcome = upsert(gh, repo, number, cfg, body, create=False)
    notice(f"The pull request reopened; the preview comment now says a build is pending ({outcome}).")
    return outcome, "pending"


def retract_removed(
    gh: GitHub, repo: str, number: int, cfg: CommentConfig, removed_urls: list[str], publish_url: str
) -> tuple[str, str]:
    """The pull request reopened while its cleanup ran: stop advertising a preview that was deleted.

    Only a ready comment whose exact (immutable) URL was among the deleted deployments is
    replaced. A newer ready comment points at a different deployment and stays.
    """
    status, head_sha = pr_status(gh, repo, number, "")
    if status != "open":
        return "skipped", "none"
    owned = owned_comments(gh, repo, number, cfg)
    if not owned:
        return "skipped", "none"
    body = str(owned[0].get("body") or "")
    url = parse_ready_url(body)
    if parse_meta(body)[1] != "ready" or url not in removed_urls:
        return "unchanged", "none"
    pending = build_body(cfg.marker, cfg.title, "pending", head_sha, "", "", publish_url)
    outcome = upsert(gh, repo, number, cfg, pending, create=False)
    notice(f"The advertised preview was removed by a cleanup that overlapped a reopen ({outcome}).")
    return outcome, "pending"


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
    gh: GitHub,
    repo: str,
    number: int,
    cfg: CommentConfig,
    sha: str,
    build_url: str,
    publish_url: str,
    cleaned: bool = False,
) -> str:
    """A run that published nothing because the pull request changed: keep the comment honest.

    `cleaned` means this run itself removed and verified every preview deployment.
    """
    status, head_sha = pr_status(gh, repo, number, sha)
    if status == "closed":
        return write_closed(gh, repo, number, cfg, "removed" if cleaned else "closed", build_url, publish_url)
    if status == "moved":
        return withdraw_stale(gh, repo, number, cfg, head_sha, build_url, publish_url)
    return "unchanged"


def settle_cleanup_failed(
    gh: GitHub, repo: str, number: int, cfg: CommentConfig, build_url: str, publish_url: str
) -> str:
    """The publisher found the pull request closed but could not remove its preview deployments."""
    status, _head = pr_status(gh, repo, number, "")
    if status != "closed":
        return "skipped"
    return write_closed(gh, repo, number, cfg, "cleanup-failed", build_url, publish_url)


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
