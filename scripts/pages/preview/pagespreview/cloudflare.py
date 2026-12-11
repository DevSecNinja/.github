"""Cloudflare Pages API calls for the preview publisher.

Only Direct Upload previews of the one approved project are touched. The API
token is account-scoped, so this code pins the project name, validates that
project before every deploy or delete, and deletes only deployments whose
branch is exactly the one the publisher assigned to the pull request.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Any

from . import util
from .util import (
    ACCOUNT_RE,
    DEPLOYMENT_ID_RE,
    PROJECT_RE,
    SHA_RE,
    HttpError,
    JsonApi,
    PreviewError,
    env,
    notice,
    require_match,
    safe,
    warning,
)

DEFAULT_API_BASE = "https://api.cloudflare.com/client/v4"
SUBDOMAIN_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,62}\.pages\.dev$")
HASH_RE = re.compile(r"^[0-9a-f]{8}$")
MAX_LIST_PAGES = 200
FAILED_STAGES = ("failure", "canceled")


def deploy_branch(pr_number: int) -> str:
    return f"pr-{pr_number}"


@dataclass
class Project:
    name: str
    subdomain: str


class Cloudflare:
    def __init__(self, token: str, account_id: str, project: str, api_base: str | None = None):
        if not token:
            raise PreviewError("CLOUDFLARE_API_TOKEN is empty: the deployment environment must supply it")
        self.account_id = require_match(ACCOUNT_RE, account_id, "CLOUDFLARE_ACCOUNT_ID")
        self.project = require_match(PROJECT_RE, project, "cloudflare-project-name")
        base = api_base or DEFAULT_API_BASE
        # Loopback is accepted so tests can point at a stub server; real runs never set this.
        if base != DEFAULT_API_BASE and not base.startswith("http://127.0.0.1:"):
            raise PreviewError("CLOUDFLARE_API_BASE is not an allowed endpoint")
        self.api = JsonApi(base, {"Authorization": f"Bearer {token}", "Accept": "application/json"})
        self._base_path = f"/accounts/{self.account_id}/pages/projects/{self.project}"

    @classmethod
    def from_env(cls) -> Cloudflare:
        return cls(
            env("CLOUDFLARE_API_TOKEN"),
            env("CLOUDFLARE_ACCOUNT_ID"),
            env("CLOUDFLARE_PROJECT_NAME", required=True),
            env("CLOUDFLARE_API_BASE") or None,
        )

    def _result(self, response: util.Response) -> Any:
        body = response.json()
        if not isinstance(body, dict) or body.get("success") is not True:
            raise PreviewError("Cloudflare reported an unsuccessful response")
        return body

    # Project -------------------------------------------------------------

    def check_project(self, pr_number: int | None = None) -> Project:
        """Require the pinned project to be a Direct Upload project that serves only pages.dev."""
        response = self.api.call("GET", self._base_path)
        project = self._result(response).get("result") or {}
        if project.get("name") != self.project:
            raise PreviewError("Cloudflare returned a different project than the pinned one")
        if project.get("source"):
            raise PreviewError("the Cloudflare project is Git-connected; previews need a Direct Upload project")
        subdomain = str(project.get("subdomain") or "")
        if not SUBDOMAIN_RE.fullmatch(subdomain):
            raise PreviewError("the Cloudflare project has an unexpected pages.dev subdomain")
        domains = project.get("domains") or []
        extra = [item for item in domains if not str(item).endswith(".pages.dev")]
        if extra:
            raise PreviewError("the Cloudflare project serves a custom domain; use a dedicated preview-only project")
        if pr_number is not None and project.get("production_branch") == deploy_branch(pr_number):
            raise PreviewError("the pull request branch name equals the project production branch")
        return Project(name=self.project, subdomain=subdomain)

    # Deployments -----------------------------------------------------------

    def list_deployments(self) -> list[dict[str, Any]]:
        """Every preview deployment of the project, across all pages."""
        found: list[dict[str, Any]] = []
        for page in range(1, MAX_LIST_PAGES + 1):
            response = self.api.call(
                "GET",
                f"{self._base_path}/deployments",
                params={"env": "preview", "page": page, "per_page": 25},
            )
            body = self._result(response)
            batch = body.get("result")
            if not isinstance(batch, list):
                raise PreviewError("Cloudflare returned an unexpected deployment list")
            found.extend(item for item in batch if isinstance(item, dict))
            info = body.get("result_info") or {}
            total_pages = info.get("total_pages")
            if isinstance(total_pages, int):
                if page >= total_pages:
                    return found
            elif len(batch) < 25:
                return found
        raise PreviewError("the Cloudflare project has more deployments than this tool will page through")

    @staticmethod
    def metadata(deployment: dict[str, Any]) -> dict[str, Any]:
        trigger = deployment.get("deployment_trigger") or {}
        return trigger.get("metadata") or {}

    def for_branch(self, deployments: list[dict[str, Any]], branch: str) -> list[dict[str, Any]]:
        """Preview deployments of this project whose branch is exactly `branch`."""
        return [
            item
            for item in deployments
            if item.get("environment") == "preview"
            and self.metadata(item).get("branch") == branch
            and item.get("project_name", self.project) == self.project
        ]

    def confirm_deployment(
        self, project: Project, pr_number: int, sha: str, url_hint: str = "", attempts: int = 5
    ) -> dict[str, Any]:
        """The deployment that wrangler just created, identified through the API rather than its output."""
        require_match(SHA_RE, sha, "head commit")
        branch = deploy_branch(pr_number)
        url_re = re.compile(rf"^https://[0-9a-f]{{8}}\.{re.escape(project.subdomain)}$")
        for attempt in range(1, attempts + 1):
            matches = [
                item
                for item in self.for_branch(self.list_deployments(), branch)
                if self.metadata(item).get("commit_hash") == sha
                and isinstance(item.get("url"), str)
                and url_re.fullmatch(item["url"])
                and (not url_hint or item["url"] == url_hint.rstrip("/"))
            ]
            if matches:
                matches.sort(key=lambda item: str(item.get("created_on") or ""), reverse=True)
                deployment = matches[0]
                require_match(DEPLOYMENT_ID_RE, str(deployment.get("id")), "deployment id")
                if deployment.get("uses_functions"):
                    raise PreviewError("the deployment uses Cloudflare Functions, which previews must not")
                stage = deployment.get("latest_stage") or {}
                if stage.get("status") in FAILED_STAGES:
                    raise PreviewError(
                        f"the Cloudflare deployment stage {safe(stage.get('name'))} ended as {safe(stage.get('status'))}"
                    )
                return deployment
            if attempt < attempts:
                util.SLEEP(min(2 * attempt, 10))
        raise PreviewError("the new deployment is not listed by Cloudflare for this pull request and commit")

    def delete_deployment(self, deployment_id: str) -> str:
        """'deleted' or 'gone'; any other outcome raises."""
        require_match(DEPLOYMENT_ID_RE, deployment_id, "deployment id")
        response = self.api.call(
            "DELETE",
            f"{self._base_path}/deployments/{deployment_id}",
            params={"force": "true"},
            ok_statuses=(404,),
        )
        if response.status == 404:
            return "gone"
        self._result(response)
        return "deleted"

    def cleanup_branch(self, project: Project, pr_number: int) -> dict[str, Any]:
        """Delete every preview deployment of the pull request's branch and verify none remain."""
        branch = deploy_branch(pr_number)
        targets = self.for_branch(self.list_deployments(), branch)
        deleted, failed, urls = 0, [], []
        for item in targets:
            deployment_id = str(item.get("id"))
            try:
                outcome = self.delete_deployment(deployment_id)
            except (PreviewError, HttpError) as exc:
                failed.append(f"{safe(deployment_id, 40)}: {exc}")
                continue
            deleted += outcome == "deleted"
            if isinstance(item.get("url"), str):
                urls.append(item["url"])
            urls.extend(str(alias) for alias in item.get("aliases") or [] if isinstance(alias, str))
        remaining: list[str] = []
        verified = True
        try:
            for attempt in range(1, 4):
                remaining = [str(item.get("id")) for item in self.for_branch(self.list_deployments(), branch)]
                if not remaining or attempt == 3:
                    break
                util.SLEEP(2 * attempt)
        except (PreviewError, HttpError) as exc:
            # The deletions above stay known even when the proof that nothing remains is missing.
            verified = False
            warning(f"Could not list the deployments of {branch} to verify the cleanup: {exc}")
        notice(
            f"Cloudflare preview cleanup for {branch}: {len(targets)} found, {deleted} deleted, {len(failed)} failed."
        )
        for message in failed:
            warning(f"Could not delete a deployment: {message}")
        if remaining:
            warning(f"{len(remaining)} deployment(s) of {branch} are still listed after cleanup")
        return {
            "found": len(targets),
            "deleted": deleted,
            "failed": len(failed),
            "remaining": len(remaining),
            "verified": verified,
            "urls": urls,
        }


def probe_gone(urls: list[str]) -> int:
    """How many of the removed URLs still answer 200; informational because caches can lag."""
    still = 0
    for url in urls[:10]:
        if not re.fullmatch(r"https://[A-Za-z0-9.-]+\.pages\.dev", url):
            continue
        try:
            response = util.request("GET", url, retries=1, timeout=15, max_bytes=65536)
        except PreviewError:
            continue
        if response.status == 200:
            still += 1
            warning(f"A removed preview URL still answers: {util.url_label(url)}")
    return still
