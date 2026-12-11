"""Caller-configured, credential-free checks of a freshly deployed preview.

The caller passes a JSON "verify spec" describing the pages, content and
assets that must be present. This module only fetches the immutable preview
URL anonymously over plain HTTP, never executes what it fetches and sends no
credentials, so a malicious site cannot reach any publisher secret through it.
"""

from __future__ import annotations

import json
import re
import urllib.parse
from html.parser import HTMLParser
from typing import Any

from . import util
from .util import PreviewError, request, safe, url_label

MAX_REDIRECTS = 5
MAX_PATTERN_LENGTH = 500
PATH_RE = re.compile(r"^/[^\s#]*$")
PAGES_DEV_URL_RE = re.compile(r"^https://[0-9a-f]{8}\.[a-z0-9][a-z0-9-]{0,62}\.pages\.dev$")

TOP_KEYS = {"pages", "retries", "retry_delay", "timeout", "max_body_bytes", "max_assets"}
PAGE_KEYS = {"path", "status", "content_type", "contains", "not_contains", "matches", "links", "check_assets", "json"}
ASSET_ATTRS = (
    ("link", "href"),
    ("script", "src"),
    ("img", "src"),
    ("img", "srcset"),
    ("source", "src"),
    ("source", "srcset"),
)


class Spec:
    def __init__(self, raw: dict[str, Any], sha: str, pr_number: str):
        self.sha = sha
        self.pr_number = pr_number
        unknown = set(raw) - TOP_KEYS
        if unknown:
            raise PreviewError(f"verify-spec has unknown keys: {safe(sorted(unknown))}")
        self.retries = self._bounded(raw, "retries", 6, 1, 20)
        self.retry_delay = self._bounded(raw, "retry_delay", 5, 0, 30)
        self.timeout = self._bounded(raw, "timeout", 20, 1, 60)
        self.max_body_bytes = self._bounded(raw, "max_body_bytes", 5 * 1024 * 1024, 1024, 20 * 1024 * 1024)
        self.max_assets = self._bounded(raw, "max_assets", 500, 1, 2000)
        pages = raw.get("pages")
        if not isinstance(pages, list) or not pages or len(pages) > 50:
            raise PreviewError("verify-spec needs between 1 and 50 pages")
        self.pages = [self._page(page) for page in pages]

    @staticmethod
    def _bounded(raw: dict[str, Any], key: str, default: int, low: int, high: int) -> int:
        value = raw.get(key, default)
        if isinstance(value, bool) or not isinstance(value, int) or not low <= value <= high:
            raise PreviewError(f"verify-spec {key} must be an integer between {low} and {high}")
        return value

    def sub(self, text: Any) -> Any:
        """Substitute the placeholders in every string, including those nested in lists and objects."""
        if isinstance(text, str):
            return text.replace("{short_sha}", self.sha[:7]).replace("{sha}", self.sha).replace("{pr}", self.pr_number)
        if isinstance(text, list):
            return [self.sub(item) for item in text]
        if isinstance(text, dict):
            return {self.sub(key): self.sub(value) for key, value in text.items()}
        return text

    def _strings(self, page: dict[str, Any], key: str) -> list[str]:
        value = page.get(key, [])
        if not isinstance(value, list) or len(value) > 200 or not all(isinstance(item, str) and item for item in value):
            raise PreviewError(f"verify-spec {key} must be a list of non-empty strings")
        return [self.sub(item) for item in value]

    def _page(self, page: Any) -> dict[str, Any]:
        if not isinstance(page, dict) or set(page) - PAGE_KEYS:
            raise PreviewError(
                f"verify-spec page has unknown keys: {safe(sorted(set(page) - PAGE_KEYS)) if isinstance(page, dict) else ''}"
            )
        path = self.sub(page.get("path"))
        if not isinstance(path, str) or not PATH_RE.fullmatch(path):
            raise PreviewError("verify-spec page path must start with a slash and hold no spaces or fragment")
        status = page.get("status", 200)
        if isinstance(status, bool) or not isinstance(status, int) or not 100 <= status <= 599:
            raise PreviewError("verify-spec page status must be an HTTP status code")
        content_type = page.get("content_type", "")
        if not isinstance(content_type, str):
            raise PreviewError("verify-spec content_type must be a string")
        matches = []
        for item in page.get("matches", []):
            if not isinstance(item, dict) or set(item) - {"pattern", "min", "max"} or "pattern" not in item:
                raise PreviewError("verify-spec matches items take pattern, min and max")
            pattern = self.sub(item["pattern"])
            if not isinstance(pattern, str) or not pattern or len(pattern) > MAX_PATTERN_LENGTH:
                raise PreviewError("verify-spec match pattern is empty or too long")
            try:
                compiled = re.compile(pattern, re.MULTILINE)
            except re.error as exc:
                raise PreviewError(f"verify-spec match pattern does not compile: {exc}") from exc
            low = item.get("min", 1)
            high = item.get("max")
            if isinstance(low, bool) or not isinstance(low, int) or low < 0:
                raise PreviewError("verify-spec match min must be a non-negative integer")
            if high is not None and (isinstance(high, bool) or not isinstance(high, int) or high < low):
                raise PreviewError("verify-spec match max must be an integer not below min")
            matches.append({"pattern": compiled, "source": pattern, "min": low, "max": high})
        checks = []
        for item in page.get("json", []):
            if not isinstance(item, dict) or set(item) - {"path", "equals"} or not isinstance(item.get("path"), str):
                raise PreviewError("verify-spec json items take path and equals")
            checks.append(
                {"path": self.sub(item["path"]), "has_equals": "equals" in item, "equals": self.sub(item.get("equals"))}
            )
        return {
            "path": path,
            "status": status,
            "content_type": content_type.lower(),
            "contains": self._strings(page, "contains"),
            "not_contains": self._strings(page, "not_contains"),
            "matches": matches,
            "links": self._strings(page, "links"),
            "check_assets": bool(page.get("check_assets", False)),
            "json": checks,
        }


def load_spec(text: str, sha: str, pr_number: str) -> Spec:
    try:
        raw = json.loads(text)
    except ValueError as exc:
        raise PreviewError("verify-spec is not valid JSON") from exc
    if not isinstance(raw, dict):
        raise PreviewError("verify-spec must be a JSON object")
    return Spec(raw, sha, pr_number)


def parse_srcset(value: str) -> list[str]:
    """The candidate URLs of an img/source srcset, split the way the HTML standard does.

    A candidate URL is a run of non-whitespace characters, so a comma inside one (a `data:` URL)
    does not start a new candidate. Trailing commas belong to the separator, not to the URL.
    """
    urls: list[str] = []
    pos, size = 0, len(value)
    while pos < size:
        while pos < size and (value[pos].isspace() or value[pos] == ","):
            pos += 1
        start = pos
        while pos < size and not value[pos].isspace():
            pos += 1
        url = value[start:pos]
        if not url:
            break
        if url.endswith(","):
            url = url.rstrip(",")
        else:
            depth = 0
            while pos < size:
                char = value[pos]
                pos += 1
                if char == "(":
                    depth += 1
                elif char == ")" and depth:
                    depth -= 1
                elif char == "," and not depth:
                    break
        if url:
            urls.append(url)
    return urls


class _References(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.assets: list[str] = []
        self.anchors: list[str] = []
        self.base: str | None = None

    def handle_starttag(self, tag: str, attrs: Any) -> None:
        values = {name: value for name, value in attrs if value}
        # The first <base> that has an href wins, even when that href is empty.
        if tag == "base" and self.base is None and any(name == "href" for name, _value in attrs):
            self.base = dict(attrs).get("href") or ""
        for asset_tag, attribute in ASSET_ATTRS:
            if tag == asset_tag and attribute in values:
                if attribute == "srcset":
                    self.assets.extend(parse_srcset(values[attribute]))
                else:
                    self.assets.append(values[attribute])
        if tag == "a" and "href" in values:
            self.anchors.append(values["href"])


def same_origin(origin: str, url: str) -> bool:
    return url == origin or url.startswith((origin + "/", origin + "?"))


def origin_of(url: str) -> str:
    parts = urllib.parse.urlsplit(url)
    return f"{parts.scheme}://{parts.netloc}"


def fetch(origin: str, path: str, spec: Spec, as_text: bool = True) -> tuple[int, dict[str, str], str, str]:
    """GET a path of the preview, following same-origin redirects only; returns status, headers, final URL, body."""
    url = origin + path
    for _ in range(MAX_REDIRECTS + 1):
        response = request(
            "GET", url, timeout=spec.timeout, retries=2, max_bytes=spec.max_body_bytes, deadline_seconds=spec.timeout
        )
        if response.status in (301, 302, 303, 307, 308):
            target = urllib.parse.urljoin(url, response.headers.get("location", ""))
            target = urllib.parse.urldefrag(target)[0]
            if not same_origin(origin, target):
                raise PreviewError(f"{safe(path)} redirects away from the preview origin")
            url = target
            continue
        body = response.body.decode("utf-8", errors="replace") if as_text else ""
        return response.status, response.headers, url, body
    raise PreviewError(f"{safe(path)} redirects too many times")


def walk_json(data: Any, dotted: str) -> tuple[bool, Any]:
    current = data
    for part in dotted.split("."):
        if isinstance(current, dict) and part in current:
            current = current[part]
        elif isinstance(current, list) and part.isdigit() and int(part) < len(current):
            current = current[int(part)]
        else:
            return False, None
    return True, current


def check_page(origin: str, page: dict[str, Any], spec: Spec) -> list[str]:
    problems: list[str] = []
    label = safe(page["path"])
    status, headers, final_url, body = fetch(origin, page["path"], spec)
    if status != page["status"]:
        return [f"{label} answered {status}, expected {page['status']}"]
    if page["content_type"] and page["content_type"] not in headers.get("content-type", "").lower():
        problems.append(f"{label} has content type {safe(headers.get('content-type', ''))}")
    for needle in page["contains"]:
        if needle not in body:
            problems.append(f"{label} does not contain {safe(needle)}")
    for needle in page["not_contains"]:
        if needle in body:
            problems.append(f"{label} contains {safe(needle)}, which it must not")
    for item in page["matches"]:
        count = len(item["pattern"].findall(body))
        if count < item["min"] or (item["max"] is not None and count > item["max"]):
            problems.append(
                f"{label} has {count} matches of {safe(item['source'], 60)}, outside {item['min']}..{item['max']}"
            )
    if page["json"]:
        try:
            data = json.loads(body)
        except ValueError:
            problems.append(f"{label} is not valid JSON")
        else:
            for check in page["json"]:
                found, value = walk_json(data, check["path"])
                if not found or (check["has_equals"] and value != check["equals"]):
                    problems.append(f"{label} JSON path {safe(check['path'], 60)} is missing or different")
    if page["links"] or page["check_assets"]:
        problems.extend(check_references(origin, page, final_url, body, spec))
    return problems


def resolve_same_origin(origin: str, base: str, reference: str) -> str | None:
    if not reference or reference.startswith(("#", "data:", "mailto:", "javascript:")):
        return None
    target = urllib.parse.urldefrag(urllib.parse.urljoin(base, reference))[0]
    return target if same_origin(origin, target) else None


def check_references(origin: str, page: dict[str, Any], final_url: str, body: str, spec: Spec) -> list[str]:
    parser = _References()
    parser.feed(body)
    parser.close()
    problems: list[str] = []
    wanted: set[str] = set()
    # A browser resolves relative references against the first <base href>, falling back to the page URL.
    # The HTML standard also falls back for a base that is a data: or javascript: URL.
    document_base = final_url
    if parser.base is not None:
        candidate = urllib.parse.urljoin(final_url, parser.base)
        if urllib.parse.urlsplit(candidate).scheme.lower() not in ("data", "javascript"):
            document_base = candidate
    anchors = {
        target for target in (resolve_same_origin(origin, document_base, item) for item in parser.anchors) if target
    }
    for expected in page["links"]:
        target = urllib.parse.urldefrag(urllib.parse.urljoin(origin + "/", expected))[0]
        if target not in anchors and target.rstrip("/") not in {item.rstrip("/") for item in anchors}:
            problems.append(f"{safe(page['path'])} does not link to {safe(expected)}")
        wanted.add(target)
    if page["check_assets"]:
        wanted.update(
            target for target in (resolve_same_origin(origin, document_base, item) for item in parser.assets) if target
        )
    if len(wanted) > spec.max_assets:
        problems.append(f"{safe(page['path'])} references more than {spec.max_assets} local resources")
        return problems
    for target in sorted(wanted):
        status, _headers, _final, _body = fetch(origin, target[len(origin) :] or "/", spec, as_text=False)
        if status != 200:
            problems.append(f"{url_label(target)} answered {status}")
    return problems


def verify(origin: str, spec: Spec) -> None:
    """Run every page check, retrying for propagation; raises with the remaining problems."""
    if not (PAGES_DEV_URL_RE.fullmatch(origin) or origin.startswith("http://127.0.0.1:")):
        raise PreviewError("the preview URL is not an immutable pages.dev deployment URL")
    problems: list[str] = []
    for attempt in range(1, spec.retries + 1):
        problems = []
        for page in spec.pages:
            try:
                problems.extend(check_page(origin, page, spec))
            except PreviewError as exc:
                problems.append(str(exc))
        if not problems:
            util.notice(f"Preview verified: {len(spec.pages)} page(s) passed on attempt {attempt}.")
            return
        if attempt < spec.retries:
            util.SLEEP(spec.retry_delay)
    for problem in problems[:25]:
        util.error(f"Preview check failed: {problem}")
    raise PreviewError(f"{len(problems)} preview check(s) failed")
