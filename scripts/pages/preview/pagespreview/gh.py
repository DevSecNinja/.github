"""A small GitHub REST client for the publisher's read and comment calls."""

from __future__ import annotations

import os
from typing import Any

from .util import JsonApi, PreviewError, env


class GitHub:
    def __init__(self, token: str, api_url: str | None = None):
        if not token:
            raise PreviewError("GITHUB_TOKEN is required")
        base = api_url or os.environ.get("GITHUB_API_URL") or "https://api.github.com"
        self.api = JsonApi(
            base,
            {
                "Authorization": f"Bearer {token}",
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
            },
        )

    @classmethod
    def from_env(cls) -> GitHub:
        return cls(env("GITHUB_TOKEN", required=True))

    def get(self, path: str, params: dict[str, Any] | None = None) -> Any:
        response = self.api.call("GET", path, params=params)
        return response.json()

    def get_or_none(self, path: str, params: dict[str, Any] | None = None) -> Any:
        response = self.api.call("GET", path, params=params, ok_statuses=(404,))
        return None if response.status == 404 else response.json()

    def paginate(
        self,
        path: str,
        params: dict[str, Any] | None = None,
        key: str | None = None,
        max_pages: int = 50,
    ) -> list[dict[str, Any]]:
        """Every item of a paginated list. Fails rather than truncating after max_pages."""
        per_page = 100

        def fetch(page: int) -> list[dict[str, Any]]:
            query = dict(params or {})
            query.update({"per_page": per_page, "page": page})
            data = self.get(path, query)
            batch = data.get(key) if key else data
            if not isinstance(batch, list):
                raise PreviewError(f"unexpected list response from {path}")
            return batch

        items: list[dict[str, Any]] = []
        for page in range(1, max_pages + 1):
            batch = fetch(page)
            items.extend(batch)
            if len(batch) < per_page:
                return items
        # Every permitted page was full: that only overflows when one more page still has items.
        if fetch(max_pages + 1):
            raise PreviewError(f"{path} has more than {max_pages * per_page} items")
        return items

    def send(self, method: str, path: str, body: dict[str, Any]) -> Any:
        # Creating is not retried: a timed-out POST may have succeeded.
        retries = 1 if method == "POST" else 4
        return self.api.call(method, path, body=body, retries=retries).json()

    # Typed helpers ---------------------------------------------------------

    def repo(self, repo: str) -> dict[str, Any]:
        return self.get(f"/repos/{repo}")

    def pull_request(self, repo: str, number: int) -> dict[str, Any]:
        return self.get(f"/repos/{repo}/pulls/{number}")

    def comments(self, repo: str, number: int) -> list[dict[str, Any]]:
        return self.paginate(f"/repos/{repo}/issues/{number}/comments")

    def issue_events(self, repo: str, number: int) -> list[dict[str, Any]]:
        return self.paginate(f"/repos/{repo}/issues/{number}/events")
