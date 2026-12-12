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
META_RE = re.compile(r"^<!-- preview-meta sha=([0-9a-f]{40}|none) state=([a-z-]{1,20})(?: close=([0-9]{1,20}))? -->$")
# Identifies the latest close of a pull request (see close_mark); "0" means it was never closed.
CLOSE_MARK_RE = re.compile(r"^[0-9]{1,20}$")

STATES = (
    "ready",
    "pending",
    "build-failed",
    "not-built",
    "failed",
    "unavailable",
    "closed",
    "removed",
    "cleanup-failed",
)
# Only a finished, verified preview may start a comment; every other state only updates one.
CREATE_STATES = ("ready",)
# States that describe the build of one commit. They are only valid for the close mark that
# build was resolved under, so a result from before a close and reopen never replaces what a
# newer publisher wrote.
COMMIT_STATES = ("ready", "build-failed", "not-built", "failed", "unavailable")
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
    "not-built": "No finished build exists for this commit, so there is no preview to show. Re-run the build to get one.",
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
    close_mark: str = "",
) -> str:
    require_match(MARKER_RE, marker, "preview-comment-marker")
    require_match(TITLE_RE, title, "comment-title")
    if state not in STATES:
        raise PreviewError(f"unknown comment state {safe(state)}")
    if sha:
        require_match(SHA_RE, sha, "commit SHA")
    meta = f"<!-- preview-meta sha={sha or 'none'} state={state}"
    commit = f"`{sha}`" if sha else "the latest commit"
    details = []
    if state == "ready":
        if not sha:
            raise PreviewError("a ready comment needs the commit SHA")
        require_match(READY_URL_RE, preview_url, "preview URL")
        meta += f" close={require_match(CLOSE_MARK_RE, close_mark, 'close mark')}"
        details += [
            f"**Preview ready:** {preview_url}",
            "",
            f"Built from commit {commit}. The link is permanent for this commit and is removed when the pull request closes.",
        ]
    else:
        if state == "removed" and close_mark:
            # Lets a failure reported late for the same close be told apart from one for a later close.
            meta += f" close={require_match(CLOSE_MARK_RE, close_mark, 'close mark')}"
        details.append(MESSAGES[state])
        if sha and state in COMMIT_STATES:
            details += ["", f"Commit: {commit}"]
    lines = [marker, meta + " -->", f"### {title}", ""] + details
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
    found = _meta(body)
    return (found.group(1), found.group(2)) if found else ("", "")


def parse_close_mark(body: str) -> str:
    """The close mark a ready comment was published under, or an empty string."""
    found = _meta(body)
    return (found.group(3) or "") if found else ""


def _meta(body: str) -> re.Match[str] | None:
    lines = body.split("\n", 2)
    return META_RE.fullmatch(lines[1].rstrip("\r")) if len(lines) > 1 else None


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


def current_close_mark(gh: GitHub, repo: str, number: int) -> str:
    """Identifies the latest time the pull request was closed: the id of its newest `closed` event.

    GitHub numbers events in order, so a different mark means a close happened in between.
    A preview deployed before that close may since have been deleted by a cleanup, so a
    ready comment is only valid under the mark its deployment started under. "0" means the
    pull request was never closed.
    """
    ids = [
        item["id"]
        for item in gh.issue_events(repo, number)
        if item.get("event") == "closed" and isinstance(item.get("id"), int)
    ]
    return str(max(ids, default=0))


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


def outranked_by_cleanup(gh: GitHub, repo: str, number: int, cfg: CommentConfig, state: str) -> bool:
    """Whether the owned comment already holds a cleanup result that a write of `state` must not replace.

    A publisher that merely sees the closed pull request never replaces either cleanup result. A
    `cleanup-failed` reported late, for example by a delayed publisher run, never replaces a
    verified `removed` recorded for the same close. A failure for a later close still shows, because
    the comment's `removed` then carries an older close mark.
    """
    owned = owned_comments(gh, repo, number, cfg)
    if not owned:
        return False
    body = str(owned[0].get("body") or "")
    stored = parse_meta(body)[1]
    if state == "closed":
        return stored in CLEANUP_RESULT_STATES
    if state == "cleanup-failed":
        return stored == "removed" and parse_close_mark(body) == current_close_mark(gh, repo, number)
    return False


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
    close_mark: str = "",
) -> tuple[str, str]:
    """Write one state for the commit `sha`, re-checking the pull request before and after.

    Returns (action, effective state): the state the comment ended up in because of this
    call, which differs from `state` when the pull request closed or the head moved on.
    A publisher for a commit that is no longer the head never advertises its result. It
    only withdraws an older advertised preview so the comment does not claim a stale build
    is current. The effective state is `superseded` then, and `none` when nothing was written.

    `close_mark` is the pull request's close mark from before the build was resolved. A
    result for a commit is written only while it still matches: a close since then may have
    made a cleanup delete the deployment, and a publisher from before a close and reopen must
    never replace what a newer one wrote. The head SHA alone cannot reveal either.
    A `not-built` note never creates a comment and never replaces a verified preview of the
    same commit; it only withdraws what no longer describes the pull request.
    """
    tracks_commit = state in COMMIT_STATES
    if tracks_commit:
        require_match(CLOSE_MARK_RE, close_mark, "close mark")
    status, head_sha = pr_status(gh, repo, number, sha if tracks_commit else "")
    if state in CLOSED_STATES:
        if status != "closed":
            notice("The pull request is open again; the closed comment was not written.")
            return "skipped", "none"
    elif status == "closed":
        return write_closed(gh, repo, number, cfg, "closed", build_url, publish_url), "closed"
    elif status == "moved":
        return withdraw_stale(gh, repo, number, cfg, head_sha, build_url, publish_url), "superseded"
    elif tracks_commit and current_close_mark(gh, repo, number) != close_mark:
        notice("The pull request was closed after this build started, so its result is not written.")
        return withdraw_stale(gh, repo, number, cfg, head_sha, build_url, publish_url), "superseded"
    elif state == "pending" and not SHA_RE.fullmatch(sha):
        sha = head_sha
    if outranked_by_cleanup(gh, repo, number, cfg, state):
        notice("The comment already reports the cleanup result; it was left as it is.")
        return "unchanged", "closed"
    if state == "not-built" and shows_verified_preview(gh, repo, number, cfg, sha, close_mark):
        notice("The comment already advertises a verified preview of this commit; it was left as it is.")
        return "unchanged", "none"
    if state == "removed":
        close_mark = current_close_mark(gh, repo, number)
    body = build_body(cfg.marker, cfg.title, state, sha, preview_url, build_url, publish_url, close_mark)
    outcome = upsert(gh, repo, number, cfg, body, create=state in CREATE_STATES)
    notice(f"Preview comment for pull request #{number}: {outcome} ({state}).")
    if tracks_commit:
        again, newer = pr_status(gh, repo, number, sha)
        if again == "closed":
            return write_closed(gh, repo, number, cfg, "closed", build_url, publish_url), "closed"
        if again == "moved":
            return withdraw_stale(gh, repo, number, cfg, newer, build_url, publish_url), "superseded"
        if current_close_mark(gh, repo, number) != close_mark:
            return withdraw_stale(gh, repo, number, cfg, newer, build_url, publish_url), "superseded"
    return outcome, state if outcome != "skipped" else "none"


def shows_verified_preview(gh: GitHub, repo: str, number: int, cfg: CommentConfig, sha: str, close_mark: str) -> bool:
    """Whether the owned comment advertises a ready preview of `sha` published under `close_mark`."""
    owned = owned_comments(gh, repo, number, cfg)
    if not owned:
        return False
    body = str(owned[0].get("body") or "")
    advertised, state = parse_meta(body)
    return state == "ready" and advertised == sha and parse_close_mark(body) == close_mark


def write_closed(
    gh: GitHub, repo: str, number: int, cfg: CommentConfig, state: str, build_url: str, publish_url: str
) -> str:
    """Record a closed pull request. `removed` is only for a verified cleanup, never inferred here."""
    if outranked_by_cleanup(gh, repo, number, cfg, state):
        notice("The comment already reports the cleanup result; it was left as it is.")
        return "unchanged"
    close_mark = current_close_mark(gh, repo, number) if state == "removed" else ""
    body = build_body(cfg.marker, cfg.title, state, "", "", build_url, publish_url, close_mark)
    outcome = upsert(gh, repo, number, cfg, body, create=False)
    notice(f"Preview comment for pull request #{number}: {outcome} ({state}).")
    return outcome


def reopen_comment(gh: GitHub, repo: str, number: int, cfg: CommentConfig, publish_url: str) -> tuple[str, str]:
    """After a reopen: keep only what is still true of the reopened pull request.

    A closed-pull-request note becomes a pending one, and so does a comment for another
    commit or a ready comment from before the latest close: a cleanup may have deleted that
    deployment, and the head SHA alone cannot tell because a deployment from before the
    close can share it. A ready comment published after the reopen carries the latest close
    mark and stays, so a delayed reopen job never erases a newer verified preview.
    """
    status, head_sha = pr_status(gh, repo, number, "")
    if status != "open":
        notice("The pull request is closed again; the reopen comment was not written.")
        return "skipped", "none"
    owned = owned_comments(gh, repo, number, cfg)
    if not owned:
        return "unchanged", "none"
    body = str(owned[0].get("body") or "")
    advertised, state = parse_meta(body)
    current = state not in CLOSED_STATES and advertised == head_sha
    if current and (state != "ready" or parse_close_mark(body) == current_close_mark(gh, repo, number)):
        notice("The comment already describes the reopened pull request; it was left as it is.")
        return "unchanged", "none"
    pending = build_body(cfg.marker, cfg.title, "pending", head_sha, "", "", publish_url)
    outcome = upsert(gh, repo, number, cfg, pending, create=False)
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
    """Replace a comment that advertises another commit or a deleted preview with a pending note.

    A comment for the current head stays when a newer publisher wrote it, which a ready
    comment shows by carrying the pull request's current close mark.
    """
    owned = owned_comments(gh, repo, number, cfg)
    if not owned:
        return "skipped"
    body = str(owned[0].get("body") or "")
    advertised, state = parse_meta(body)
    if advertised == head_sha and (state != "ready" or parse_close_mark(body) == current_close_mark(gh, repo, number)):
        notice("A newer publisher already wrote the comment for the current head.")
        return "unchanged"
    pending = build_body(cfg.marker, cfg.title, "pending", head_sha, "", "", publish_url)
    outcome = upsert(gh, repo, number, cfg, pending, create=False)
    notice(f"The preview comment now says a newer build is pending ({outcome}).")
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
    if cleaned:
        # The pull request closed and reopened during the run, which deleted its previews.
        return reopen_comment(gh, repo, number, cfg, publish_url)[0]
    return "unchanged"


def settle_cleanup_failed(
    gh: GitHub, repo: str, number: int, cfg: CommentConfig, build_url: str, publish_url: str
) -> str:
    """The publisher found the pull request closed but could not remove its preview deployments."""
    status, _head = pr_status(gh, repo, number, "")
    if status != "closed":
        return reopen_comment(gh, repo, number, cfg, publish_url)[0]
    return write_closed(gh, repo, number, cfg, "cleanup-failed", build_url, publish_url)


def snapshot(gh: GitHub, repo: str, number: int, cfg: CommentConfig) -> tuple[str, str, str]:
    """(state, commit SHA, preview URL) the owned comment shows now; ("none", "", "") without one."""
    owned = owned_comments(gh, repo, number, cfg)
    if not owned:
        return "none", "", ""
    body = str(owned[0].get("body") or "")
    sha, state = parse_meta(body)
    return state or "none", "" if sha == "none" else sha, parse_ready_url(body) if state == "ready" else ""


def derive_state(results: dict[str, str], preview_url: str) -> str | None:
    """Map the publisher's job results to a comment state; None means write nothing."""
    resolved = results.get("resolve", "")
    if resolved in ("build-failed", "not-built", "unavailable"):
        return resolved
    if resolved != "publish":
        return None
    jobs = [results.get(name, "") for name in ("stage", "deploy", "verify")]
    if "cancelled" in jobs:
        return None
    if all(item == "success" for item in jobs) and preview_url:
        return "ready"
    return "failed"
