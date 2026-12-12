"""Environment, logging, validation and HTTP helpers shared by every command."""

from __future__ import annotations

import contextlib
import hashlib
import http.client
import json
import os
import re
import socket
import ssl
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

# Tests replace this so retries do not sleep.
SLEEP = time.sleep

PROJECT_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,56}[a-z0-9])?$")
SHA_RE = re.compile(r"^[0-9a-f]{40}$")
REPO_RE = re.compile(r"^[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}$")
MARKER_RE = re.compile(r"^<!-- [A-Za-z0-9._:-]{1,64} -->$")
LOGIN_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9-]{0,38}(?:\[bot\])?$")
ACCOUNT_RE = re.compile(r"^[0-9a-f]{32}$")
DEPLOYMENT_ID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
WORKFLOW_PATH_RE = re.compile(r"^\.github/workflows/[A-Za-z0-9._-]+\.ya?ml$")
ARTIFACT_NAME_RE = re.compile(r"^[A-Za-z0-9._-]{1,100}$")
DIGEST_RE = re.compile(r"^sha256:[0-9a-f]{64}$")
TITLE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 ._,:()/-]{0,79}$")

LOOPBACK_HOSTS = ("127.0.0.1", "localhost", "::1")
USER_AGENT = "devsecninja-pages-preview"


class PreviewError(Exception):
    """A condition that must fail the job."""


class HttpError(PreviewError):
    def __init__(self, status: int, url: str, body: bytes = b""):
        super().__init__(f"HTTP {status} from {url_label(url)}")
        self.status = status
        self.body = body


def url_label(url: str) -> str:
    """A URL without query or fragment, which can carry signed tokens."""
    parts = urllib.parse.urlsplit(url)
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, parts.path, "", ""))


def safe(value: Any, limit: int = 120) -> str:
    """Untrusted text as one quoted ASCII token, safe to put in a log line."""
    text = str(value)
    cut = text[:limit] + ("..." if len(text) > limit else "")
    return json.dumps(cut, ensure_ascii=True)


def annotate(level: str, message: str) -> None:
    escaped = message.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    print(f"::{level}::{escaped}", flush=True)


def notice(message: str) -> None:
    annotate("notice", message)


def warning(message: str) -> None:
    annotate("warning", message)


def error(message: str) -> None:
    annotate("error", message)


def set_output(name: str, value: Any) -> None:
    text = str(value)
    if "\n" in text or "\r" in text:
        raise PreviewError(f"output {name} must be a single line")
    line = f"{name}={text}\n"
    path = os.environ.get("GITHUB_OUTPUT")
    if path:
        with open(path, "a", encoding="utf-8", newline="\n") as handle:
            handle.write(line)
    else:
        print(line, end="")


def env(name: str, default: str = "", required: bool = False) -> str:
    value = os.environ.get(name, default)
    if required and not value:
        raise PreviewError(f"{name} is required")
    return value


def env_int(name: str, default: int, minimum: int, maximum: int) -> int:
    raw = os.environ.get(name, "")
    if raw == "":
        return default
    if not re.fullmatch(r"[0-9]{1,15}", raw):
        raise PreviewError(f"{name} must be a non-negative integer")
    value = int(raw)
    if value < minimum or value > maximum:
        raise PreviewError(f"{name} must be between {minimum} and {maximum}")
    return value


def require_match(pattern: re.Pattern[str], value: str, what: str) -> str:
    if not isinstance(value, str) or not pattern.fullmatch(value):
        raise PreviewError(f"{what} has an unexpected format")
    return value


def parse_time(value: Any) -> float:
    """An ISO 8601 UTC timestamp as epoch seconds."""
    if not isinstance(value, str):
        raise PreviewError("expected a timestamp")
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    from datetime import datetime, timezone

    try:
        parsed = datetime.fromisoformat(text)
    except ValueError as exc:
        raise PreviewError(f"unreadable timestamp {safe(value)}") from exc
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.timestamp()


class Response:
    def __init__(self, status: int, headers: dict[str, str], body: bytes = b"", sha256: str = "", size: int = 0):
        self.status = status
        self.headers = headers
        self.body = body
        self.sha256 = sha256
        self.size = size or len(body)

    @property
    def ok(self) -> bool:
        return 200 <= self.status < 300

    def json(self) -> Any:
        try:
            return json.loads(self.body.decode("utf-8"))
        except (UnicodeDecodeError, ValueError) as exc:
            raise PreviewError("the response is not valid JSON") from exc


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """Hand redirects back to the caller, which decides where credentials may go."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


_ACTIVE = threading.local()


def _abort(sock: Any) -> None:
    # Shutting the socket down wakes a read that is blocked in another thread on Linux,
    # which is where the publisher runs. Winsock only cancels a blocked read when the
    # handle itself is closed, so the helpers also behave on a Windows machine.
    with contextlib.suppress(OSError):
        socket.socket.shutdown(sock, socket.SHUT_RDWR)
    if os.name == "nt":
        with contextlib.suppress(OSError):
            sock._real_close()


class _Watchdog:
    """Cuts the connection of one attempt when its deadline passes, wherever a read is blocked."""

    def __init__(self, seconds: float):
        self.expired = False
        self._lock = threading.Lock()
        self._sock: Any = None
        self._ends = time.monotonic() + seconds
        self._timer = threading.Timer(seconds, self._fire)
        self._timer.daemon = True

    def __enter__(self) -> None:
        _ACTIVE.watch = self
        self._timer.start()

    def __exit__(self, *_exc: object) -> None:
        self._timer.cancel()
        _ACTIVE.watch = None

    def remaining(self) -> float:
        return max(0.001, self._ends - time.monotonic())

    def attach(self, sock: Any) -> None:
        with self._lock:
            self._sock = sock
            late = self.expired
        if late:
            _abort(sock)

    def _fire(self) -> None:
        with self._lock:
            self.expired = True
            sock = self._sock
        if sock is not None:
            _abort(sock)


def _attach_to_watchdog(sock: Any) -> None:
    watch = getattr(_ACTIVE, "watch", None)
    if watch is not None:
        watch.attach(sock)


def _bound_connect_timeout(connection: http.client.HTTPConnection) -> None:
    """Never let establishing the connection take longer than what is left of the attempt."""
    watch = getattr(_ACTIVE, "watch", None)
    if watch is not None and isinstance(connection.timeout, (int, float)):
        connection.timeout = min(connection.timeout, watch.remaining())


class _WatchedHTTPConnection(http.client.HTTPConnection):
    def connect(self) -> None:
        _bound_connect_timeout(self)
        super().connect()
        _attach_to_watchdog(self.sock)


class _WatchedHTTPSConnection(http.client.HTTPSConnection):
    def connect(self) -> None:
        # The steps of HTTPSConnection.connect, except that the TLS socket joins the watchdog before its
        # handshake starts, so a server that never answers the handshake is cut at the deadline too.
        _bound_connect_timeout(self)
        http.client.HTTPConnection.connect(self)
        _attach_to_watchdog(self.sock)
        self.sock = self._context.wrap_socket(
            self.sock, server_hostname=self._tunnel_host or self.host, do_handshake_on_connect=False
        )
        _attach_to_watchdog(self.sock)
        self.sock.do_handshake()


class _WatchedHTTPHandler(urllib.request.HTTPHandler):
    def http_open(self, req):
        return self.do_open(_WatchedHTTPConnection, req)


class _WatchedHTTPSHandler(urllib.request.HTTPSHandler):
    def __init__(self) -> None:
        self.tls_context = ssl.create_default_context()
        super().__init__(context=self.tls_context)

    def https_open(self, req):
        return self.do_open(_WatchedHTTPSConnection, req, context=self.tls_context)


_OPENER = urllib.request.build_opener(_NoRedirect, _WatchedHTTPHandler, _WatchedHTTPSHandler)
RETRY_STATUSES = (429, 500, 502, 503, 504)


def check_url(url: str) -> urllib.parse.SplitResult:
    parts = urllib.parse.urlsplit(url)
    if not parts.hostname or parts.username or parts.password:
        raise PreviewError(f"refusing URL {url_label(url)}")
    if parts.scheme == "https":
        return parts
    if parts.scheme == "http" and parts.hostname in LOOPBACK_HOSTS:
        return parts
    raise PreviewError(f"refusing non-HTTPS URL {url_label(url)}")


def _retry_delay(attempt: int, headers: dict[str, str]) -> float:
    retry_after = headers.get("retry-after", "")
    if retry_after.isdigit():
        return float(min(int(retry_after), 60))
    return float(min(2 ** (attempt - 1), 30))


def request(
    method: str,
    url: str,
    headers: dict[str, str] | None = None,
    data: bytes | None = None,
    timeout: float = 30,
    retries: int = 4,
    max_bytes: int = 16 * 1024 * 1024,
    sink: str | None = None,
    deadline_seconds: float | None = None,
) -> Response:
    """One HTTP request without following redirects.

    Retries network errors and 429/5xx answers. With `sink`, a 200 body is
    streamed to that file (at most `max_bytes`) and hashed instead of kept.
    `timeout` limits each socket operation. `deadline_seconds`, when set, also
    limits the whole attempt, headers and body included: a watchdog cuts the
    connection at the deadline even while a read is blocked on a slow sender.
    Connecting is bounded by `timeout`. A body shorter than its declared length
    is a network error, so it is retried.
    """
    check_url(url)
    request_headers = {"User-Agent": USER_AGENT}
    request_headers.update(headers or {})
    attempt = 0
    while True:
        attempt += 1
        deadline = None if deadline_seconds is None else time.monotonic() + deadline_seconds
        watch = None if deadline_seconds is None else _Watchdog(deadline_seconds)
        req = urllib.request.Request(url, data=data, method=method, headers=request_headers)  # noqa: S310
        try:
            with watch or contextlib.nullcontext():
                try:
                    reply = _OPENER.open(req, timeout=timeout)
                except urllib.error.HTTPError as exc:
                    reply = exc
                with reply:
                    status = int(reply.status if hasattr(reply, "status") else reply.code)
                    reply_headers = {key.lower(): value for key, value in reply.headers.items()}
                    if sink is not None and status == 200:
                        digest, size = _copy_to_file(reply, sink, max_bytes, deadline)
                        return Response(status, reply_headers, b"", digest, size)
                    body = _read_bounded(reply, max_bytes, deadline)
        except PreviewError:
            raise
        except (urllib.error.URLError, http.client.HTTPException, OSError) as exc:
            if attempt >= retries:
                kind = "TimeoutError" if watch is not None and watch.expired else type(exc).__name__
                raise PreviewError(f"network error talking to {url_label(url)}: {kind}") from exc
            SLEEP(_retry_delay(attempt, {}))
            continue
        if status in RETRY_STATUSES and attempt < retries:
            SLEEP(_retry_delay(attempt, reply_headers))
            continue
        return Response(status, reply_headers, body)


def _check_deadline(deadline: float | None) -> None:
    if deadline is not None and time.monotonic() >= deadline:
        raise TimeoutError("the response took longer than the request deadline")


def _check_complete(reply: Any) -> None:
    """Fail when the connection ended before the declared Content-Length arrived."""
    remaining = getattr(reply, "length", None)
    if remaining:
        raise http.client.IncompleteRead(b"", remaining)


def _read_bounded(reply: Any, max_bytes: int, deadline: float | None = None) -> bytes:
    chunks: list[bytes] = []
    total = 0
    while True:
        chunk = reply.read(65536)
        if not chunk:
            _check_complete(reply)
            _check_deadline(deadline)
            return b"".join(chunks)
        total += len(chunk)
        if total > max_bytes:
            raise PreviewError(f"response is larger than {max_bytes} bytes")
        chunks.append(chunk)
        _check_deadline(deadline)


def _copy_to_file(reply: Any, path: str, max_bytes: int, deadline: float | None = None) -> tuple[str, int]:
    digest = hashlib.sha256()
    total = 0
    with open(path, "wb") as handle:
        while True:
            chunk = reply.read(65536)
            if not chunk:
                _check_complete(reply)
                _check_deadline(deadline)
                break
            total += len(chunk)
            if total > max_bytes:
                raise PreviewError(f"download is larger than {max_bytes} bytes")
            digest.update(chunk)
            handle.write(chunk)
            _check_deadline(deadline)
    return digest.hexdigest(), total


class JsonApi:
    """A JSON REST API with bearer authentication and page-number pagination."""

    def __init__(self, base: str, headers: dict[str, str]):
        self.base = base.rstrip("/")
        self.headers = headers

    def call(
        self,
        method: str,
        path: str,
        params: dict[str, Any] | None = None,
        body: dict[str, Any] | None = None,
        retries: int = 4,
        ok_statuses: tuple[int, ...] = (),
    ) -> Response:
        """The response. Statuses in ok_statuses are returned; other failures raise HttpError."""
        if not path.startswith("/"):
            raise PreviewError("API paths start with a slash")
        url = self.base + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        headers = dict(self.headers)
        data = None
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers["Content-Type"] = "application/json"
        response = request(method, url, headers=headers, data=data, retries=retries)
        if response.status in ok_statuses:
            return response
        if not response.ok:
            raise HttpError(response.status, url, response.body[:2000])
        return response


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()
