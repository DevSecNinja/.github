"""Decide, from GitHub API data only, what a finished build run may publish.

The caller's workflow_run workflow passes the run id and attempt. Nothing in
the uploaded artifact, the event payload or the pull request branch is trusted
to say what the run was: the run, its workflow, the pull request, the commit
and the artifact are all looked up and cross-checked here.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from typing import Any

from .comment import current_close_mark
from .gh import GitHub
from .util import (
    ARTIFACT_NAME_RE,
    DIGEST_RE,
    REPO_RE,
    SHA_RE,
    WORKFLOW_PATH_RE,
    PreviewError,
    env,
    env_int,
    notice,
    parse_time,
    require_match,
    safe,
)

BUILD_FAILED_CONCLUSIONS = ("failure", "timed_out")
# More listed pull requests than this are treated as ambiguous without looking each one up.
MAX_LISTED_PULL_REQUESTS = 20


@dataclass
class ResolveConfig:
    repo: str
    run_id: int
    run_attempt: int
    workflow_path: str
    artifact_name: str
    pr_hint: int | None
    skip_authors: set[str]
    max_artifact_bytes: int
    event_name: str
    ref: str
    event_path: str
    server_url: str

    @classmethod
    def from_env(cls) -> ResolveConfig:
        hint = env("PR_NUMBER_HINT")
        if hint and not re.fullmatch(r"[1-9][0-9]{0,8}", hint):
            raise PreviewError("pull-request-number must be a positive integer")
        run_id = env("RUN_ID", required=True)
        attempt = env("RUN_ATTEMPT", required=True)
        for name, value in (("run-id", run_id), ("run-attempt", attempt)):
            if not re.fullmatch(r"[1-9][0-9]{0,17}", value):
                raise PreviewError(f"{name} must be a positive integer")
        return cls(
            repo=require_match(REPO_RE, env("GITHUB_REPOSITORY", required=True), "repository"),
            run_id=int(run_id),
            run_attempt=int(attempt),
            workflow_path=require_match(
                WORKFLOW_PATH_RE, env("BUILD_WORKFLOW_PATH", required=True), "build-workflow-path"
            ),
            artifact_name=require_match(ARTIFACT_NAME_RE, env("ARTIFACT_NAME", required=True), "artifact-name"),
            pr_hint=int(hint) if hint else None,
            skip_authors={part.strip().lower() for part in env("SKIP_AUTHORS").split(",") if part.strip()},
            max_artifact_bytes=env_int("MAX_ARTIFACT_BYTES", 262144000, 1, 4 * 1024**3),
            event_name=env("GITHUB_EVENT_NAME"),
            ref=env("GITHUB_REF"),
            event_path=env("GITHUB_EVENT_PATH"),
            server_url=env("GITHUB_SERVER_URL", "https://github.com").rstrip("/"),
        )


def skip(reason: str) -> dict[str, str]:
    notice(f"No preview will be published: {reason}.")
    return {"result": "skip", "reason": reason}


def full_name(repo: Any) -> str:
    return str((repo or {}).get("full_name") or "").lower()


def check_event(cfg: ResolveConfig) -> None:
    """The publisher belongs in a workflow_run workflow on the default branch."""
    if cfg.event_name != "workflow_run":
        raise PreviewError("the preview publisher must be called from a workflow_run workflow")
    try:
        with open(cfg.event_path, encoding="utf-8") as handle:
            payload = json.load(handle)
    except (OSError, ValueError) as exc:
        raise PreviewError("the workflow_run event payload is unreadable") from exc
    event_run = (payload or {}).get("workflow_run") or {}
    if event_run.get("id") != cfg.run_id or event_run.get("run_attempt") != cfg.run_attempt:
        raise PreviewError("run-id and run-attempt differ from the workflow_run event")


def check_workflow(gh: GitHub, cfg: ResolveConfig, run: dict[str, Any]) -> None:
    """The run must belong to the one build workflow the caller configured."""
    run_path = str(run.get("path") or "").split("@", 1)[0]
    if run_path != cfg.workflow_path:
        raise PreviewError(f"run {cfg.run_id} belongs to {safe(run_path)}, not {safe(cfg.workflow_path)}")
    file_name = cfg.workflow_path.rsplit("/", 1)[1]
    workflow = gh.get(f"/repos/{cfg.repo}/actions/workflows/{file_name}")
    if (
        workflow.get("path") != cfg.workflow_path
        or workflow.get("id") != run.get("workflow_id")
        or workflow.get("state") != "active"
    ):
        raise PreviewError(f"run {cfg.run_id} is not a run of the active workflow {safe(cfg.workflow_path)}")


def is_candidate(pull: dict[str, Any], number: int, cfg: ResolveConfig, head_sha: str) -> bool:
    """An open pull request of this repository whose head branch is at the built commit."""
    head, base = pull.get("head") or {}, pull.get("base") or {}
    return (
        pull.get("number") == number
        and pull.get("state") == "open"
        and head.get("sha") == head_sha
        and full_name(head.get("repo")) == cfg.repo.lower()
        and full_name(base.get("repo")) == cfg.repo.lower()
    )


def candidate_numbers(gh: GitHub, cfg: ResolveConfig, run: dict[str, Any], head_sha: str) -> list[int]:
    """The pull requests the run may belong to, narrowed through the API.

    The run's own list is a hint and can be stale: it may still name a pull request that has
    closed or moved on, so only the ones that are currently eligible count toward ambiguity.
    """
    listed = sorted(
        {
            int(item["number"])
            for item in run.get("pull_requests") or []
            if isinstance(item, dict) and isinstance(item.get("number"), int)
        }
    )

    def by_commit() -> list[int]:
        found = []
        for pull in gh.paginate(f"/repos/{cfg.repo}/commits/{head_sha}/pulls"):
            if isinstance(pull.get("number"), int) and is_candidate(pull, pull["number"], cfg, head_sha):
                found.append(int(pull["number"]))
        return sorted(set(found))

    if cfg.pr_hint is not None:
        known = listed or by_commit()
        if known and cfg.pr_hint not in known:
            raise PreviewError("pull-request-number is not a pull request of this run")
        return [cfg.pr_hint]
    if len(listed) > MAX_LISTED_PULL_REQUESTS:
        return listed
    current = [n for n in listed if is_candidate(gh.pull_request(cfg.repo, n), n, cfg, head_sha)]
    if current:
        return current
    found = by_commit()
    # A lone listed pull request that is not eligible still goes through check_pull_request,
    # which reports why.
    return found or (listed if len(listed) == 1 else [])


def check_pull_request(
    gh: GitHub, cfg: ResolveConfig, run: dict[str, Any], head_sha: str
) -> dict[str, str] | tuple[int, str]:
    """(number, close mark) of the one open, same-repository pull request whose head is the run's commit, or a skip.

    The close mark is read before the pull request's state, so a close that happens later
    always shows up as a different mark when the comment job compares it.
    """
    numbers = candidate_numbers(gh, cfg, run, head_sha)
    if not numbers:
        return skip("no open pull request has this commit as its head")
    if len(numbers) > 1:
        return skip("several pull requests share this commit")
    number = numbers[0]
    close_mark = current_close_mark(gh, cfg.repo, number)
    pull = gh.pull_request(cfg.repo, number)
    head, base = pull.get("head") or {}, pull.get("base") or {}
    if pull.get("number") != number:
        raise PreviewError("the pull request lookup returned a different pull request")
    if pull.get("state") != "open":
        return skip("the pull request is not open")
    if full_name(head.get("repo")) != cfg.repo.lower() or full_name(base.get("repo")) != cfg.repo.lower():
        return skip("the pull request does not come from this repository")
    if head.get("sha") != head_sha:
        return skip("the pull request head moved on since this run")
    authors = {
        str((pull.get("user") or {}).get("login") or "").lower(),
        str((run.get("actor") or {}).get("login") or "").lower(),
    }
    if authors & cfg.skip_authors:
        return skip("the pull request author or actor is on the skip list")
    return number, close_mark


def find_artifact(gh: GitHub, cfg: ResolveConfig, run: dict[str, Any], repo_id: Any) -> dict[str, Any] | None:
    artifacts = gh.paginate(
        f"/repos/{cfg.repo}/actions/runs/{cfg.run_id}/artifacts", {"name": cfg.artifact_name}, key="artifacts"
    )
    named = [item for item in artifacts if item.get("name") == cfg.artifact_name]
    if not named:
        return None
    if len(named) > 1:
        raise PreviewError(f"run {cfg.run_id} has {len(named)} artifacts named {safe(cfg.artifact_name)}")
    artifact = named[0]
    if artifact.get("expired"):
        return None
    source = artifact.get("workflow_run") or {}
    if (
        source.get("id") != cfg.run_id
        or source.get("head_sha") != run.get("head_sha")
        or source.get("repository_id") != repo_id
        or source.get("head_repository_id") != repo_id
    ):
        raise PreviewError("the artifact does not belong to the verified run, commit and repository")
    size = artifact.get("size_in_bytes")
    if not isinstance(size, int) or size <= 0 or size > cfg.max_artifact_bytes:
        raise PreviewError(f"the artifact size is outside 1..{cfg.max_artifact_bytes} bytes")
    if not DIGEST_RE.fullmatch(str(artifact.get("digest") or "")):
        raise PreviewError("the artifact has no sha256 digest to verify")
    if not isinstance(artifact.get("id"), int):
        raise PreviewError("the artifact has no numeric id")
    parse_time(artifact.get("created_at"))
    return artifact


def resolve(gh: GitHub, cfg: ResolveConfig) -> dict[str, str]:
    check_event(cfg)
    repo = gh.repo(cfg.repo)
    if full_name(repo) != cfg.repo.lower():
        raise PreviewError("the repository lookup returned a different repository")
    if cfg.ref != f"refs/heads/{repo.get('default_branch')}":
        raise PreviewError("the preview publisher must run from the default branch")

    run = gh.get(f"/repos/{cfg.repo}/actions/runs/{cfg.run_id}")
    if run.get("id") != cfg.run_id or full_name(run.get("repository")) != cfg.repo.lower():
        raise PreviewError("the run lookup returned a different run or repository")
    check_workflow(gh, cfg, run)
    latest = run.get("run_attempt")
    if not isinstance(latest, int) or latest < cfg.run_attempt:
        raise PreviewError("run-attempt is newer than the run's latest attempt")
    if latest > cfg.run_attempt:
        return skip("a newer attempt of this run exists")
    if run.get("event") != "pull_request":
        return skip("the build was not triggered by a pull request")
    if run.get("status") != "completed":
        raise PreviewError("the build run has not completed")
    head_sha = str(run.get("head_sha") or "")
    require_match(SHA_RE, head_sha, "head commit")
    head_repo = run.get("head_repository") or {}
    if full_name(head_repo) != cfg.repo.lower() or head_repo.get("id") != repo.get("id"):
        return skip("the build ran for a fork")

    conclusion = str(run.get("conclusion") or "")
    checked = check_pull_request(gh, cfg, run, head_sha)
    if isinstance(checked, dict):
        return checked
    number, close_mark = checked

    if conclusion == "success":
        result = "publish"
    elif conclusion in BUILD_FAILED_CONCLUSIONS:
        result = "build-failed"
    else:
        # A cancelled or skipped build produces nothing to publish, but the comment must not keep
        # advertising an older commit's preview as if it described this head.
        result = "not-built"
    out = {
        "result": result,
        "reason": "" if result != "not-built" else f"the build conclusion is {conclusion or 'unknown'}",
        "pr-number": str(number),
        "head-sha": head_sha,
        "close-mark": close_mark,
        "deploy-branch": f"pr-{number}",
        "run-url": f"{cfg.server_url}/{cfg.repo}/actions/runs/{cfg.run_id}/attempts/{cfg.run_attempt}",
        "build-conclusion": conclusion,
    }
    if result != "publish":
        if result == "not-built":
            notice(f"The build concluded {safe(conclusion or 'unknown')}; no preview will be published.")
        return out
    artifact = find_artifact(gh, cfg, run, repo.get("id"))
    if artifact is None:
        out.update(result="unavailable", reason="the build artifact is missing or has expired")
        return out
    out.update(
        {
            "artifact-id": str(artifact["id"]),
            "artifact-digest": artifact["digest"],
            "artifact-size": str(artifact["size_in_bytes"]),
        }
    )
    return out
