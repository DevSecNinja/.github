#!/usr/bin/env python3
"""Tests for the trusted Pages preview helpers (scripts/pages/preview).

Everything talks to a local stub server that plays GitHub, Cloudflare and the
preview site. No test touches a real network, credential or 1Password.

Run: python3 ./tests/pages-preview.py
"""

from __future__ import annotations

import contextlib
import hashlib
import http.server
import io
import json
import os
import re
import socket
import stat
import struct
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse
import warnings
import zipfile
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts" / "pages" / "preview"))

from pagespreview import archive, cli, cloudflare, comment, util, verify
from pagespreview.gh import GitHub

REPO = "octo/docs"
SHA = "a" * 40
NEW_SHA = "b" * 40
PROJECT = "docs-preview"
SUBDOMAIN = "docs-preview.pages.dev"
ACCOUNT = "0123456789abcdef0123456789abcdef"
BUILD_WORKFLOW = ".github/workflows/docs-build.yml"
MARKER = "<!-- cf-preview-comment -->"
BOT = {"login": "github-actions[bot]", "type": "Bot"}


def uid(number: int) -> str:
    return f"{number:08x}-0000-0000-0000-000000000000"


def js(status, payload, headers=None):
    head = {"Content-Type": "application/json"}
    head.update(headers or {})
    return status, head, json.dumps(payload).encode()


def make_zip(files=None, entries=None, compression=zipfile.ZIP_DEFLATED):
    """A zip of {name: bytes}, plus raw (ZipInfo, data) entries."""
    buffer = io.BytesIO()
    with warnings.catch_warnings(), zipfile.ZipFile(buffer, "w", compression) as handle:
        warnings.simplefilter("ignore", UserWarning)
        for name, data in (files or {}).items():
            handle.writestr(name, data)
        for info, data in entries or []:
            handle.writestr(info, data, compress_type=compression)
    return buffer.getvalue()


def zip_info(name, mode=None):
    info = zipfile.ZipInfo(name)
    if mode is not None:
        info.external_attr = mode << 16
    return info


GOOD_SITE = {"index.html": b"<html>hello</html>", "assets/app.css": b"body{}"}


class World:
    """State of the stub GitHub, Cloudflare and preview site."""

    def __init__(self):
        self.requests = []
        self.default_branch = "main"
        self.repo = {"id": 1, "full_name": REPO, "default_branch": "main"}
        self.workflow = {"id": 77, "path": BUILD_WORKFLOW, "state": "active"}
        self.run = {
            "id": 555,
            "path": BUILD_WORKFLOW + "@refs/heads/feature",
            "run_attempt": 1,
            "event": "pull_request",
            "status": "completed",
            "conclusion": "success",
            "head_sha": SHA,
            "head_repository": {"id": 1, "full_name": REPO},
            "repository": {"id": 1, "full_name": REPO},
            "workflow_id": 77,
            "pull_requests": [{"number": 12}],
            "actor": {"login": "alice"},
        }
        self.pulls = {12: self.new_pull(12, SHA)}
        self.commit_pulls = {}
        self.zips = {900: make_zip(GOOD_SITE)}
        self.artifacts = [self.new_artifact(900)]
        self.zip_location = None
        self.comments = []
        self.next_comment = 1
        self.events = []
        self.next_event = 4000
        self.fail_comment_post = False
        self.after_comment_write = None
        self.cf_project = {
            "name": PROJECT,
            "subdomain": SUBDOMAIN,
            "source": None,
            "production_branch": "main",
            "domains": [SUBDOMAIN],
        }
        self.deployments = []
        self.fail_delete = set()
        self.keep_after_delete = set()
        self.fail_list_after_delete = False
        self.deleted_any = False
        self.site = {}

    # Builders --------------------------------------------------------------

    @staticmethod
    def new_pull(number, sha, state="open", user="alice"):
        return {
            "number": number,
            "state": state,
            "head": {"sha": sha, "repo": {"full_name": REPO}},
            "base": {"repo": {"full_name": REPO}},
            "user": {"login": user},
        }

    def new_artifact(self, artifact_id, name="site", run_id=555, sha=SHA, **extra):
        data = self.zips.get(artifact_id, b"")
        artifact = {
            "id": artifact_id,
            "name": name,
            "size_in_bytes": len(data) or 10,
            "expired": False,
            "created_at": "2026-01-01T00:00:00Z",
            "digest": "sha256:" + hashlib.sha256(data).hexdigest(),
            "workflow_run": {"id": run_id, "head_sha": sha, "repository_id": 1, "head_repository_id": 1},
        }
        artifact.update(extra)
        return artifact

    def add_comment(self, body, user=None, created="2026-01-01T00:00:00Z"):
        item = {"id": self.next_comment, "body": body, "user": user or dict(BOT), "created_at": created}
        self.next_comment += 1
        self.comments.append(item)
        return item

    def add_event(self, kind):
        self.next_event += 1
        self.events.append({"id": self.next_event, "event": kind})
        return self.next_event

    def close_pull(self, number=12):
        self.pulls[number]["state"] = "closed"
        return self.add_event("closed")

    def reopen_pull(self, number=12):
        self.pulls[number]["state"] = "open"
        return self.add_event("reopened")

    def add_deployment(self, number, branch, sha, env="preview", project=PROJECT, hash8=None, **extra):
        hash8 = hash8 or f"{number:08x}"
        item = {
            "id": uid(number),
            "url": f"https://{hash8}.{SUBDOMAIN}",
            "aliases": [],
            "environment": env,
            "project_name": project,
            "uses_functions": False,
            "created_on": f"2026-01-01T00:00:{number % 60:02d}Z",
            "deployment_trigger": {"metadata": {"branch": branch, "commit_hash": sha}},
            "latest_stage": {"name": "deploy", "status": "success"},
        }
        item.update(extra)
        self.deployments.append(item)
        return item

    # Routing ---------------------------------------------------------------

    def handle(self, method, path, query, body, headers):
        self.requests.append((method, path, headers))
        base = rf"/repos/{re.escape(REPO)}"
        cf = rf"/accounts/{ACCOUNT}/pages/projects/{PROJECT}"
        routes = [
            ("GET", base, lambda m: js(200, self.repo)),
            ("GET", base + r"/actions/runs/(\d+)", lambda m: self.get_run(int(m[1]))),
            ("GET", base + r"/actions/workflows/([^/]+)", lambda m: js(200, self.workflow)),
            ("GET", base + r"/commits/([0-9a-f]+)/pulls", lambda m: self.paged(self.commit_pulls.get(m[1], []), query)),
            ("GET", base + r"/pulls/(\d+)", lambda m: self.get_pull(int(m[1]))),
            ("GET", base + r"/actions/runs/(\d+)/artifacts", lambda m: self.get_artifacts(query)),
            ("GET", base + r"/actions/artifacts/(\d+)/zip", lambda m: self.get_zip(int(m[1]), headers)),
            ("GET", r"/blob/(\d+)", lambda m: (200, {}, self.zips[int(m[1])])),
            ("GET", base + r"/issues/(\d+)/comments", lambda m: self.paged(self.comments, query)),
            ("GET", base + r"/issues/(\d+)/events", lambda m: self.paged(self.events, query)),
            ("POST", base + r"/issues/(\d+)/comments", lambda m: self.post_comment(body)),
            ("PATCH", base + r"/issues/comments/(\d+)", lambda m: self.patch_comment(int(m[1]), body)),
            ("GET", cf, lambda m: js(200, {"success": True, "result": self.cf_project})),
            ("GET", cf + "/deployments", lambda m: self.list_deployments(query)),
            ("DELETE", cf + r"/deployments/([0-9a-f-]+)", lambda m: self.delete_deployment(m[1])),
        ]
        for verb, pattern, handler in routes:
            found = re.fullmatch(pattern, path) if verb == method else None
            if found:
                return handler(found)
        if method == "GET" and path in self.site:
            entry = self.site[path]
            return entry(self) if callable(entry) else entry
        return js(404, {"message": "Not Found"})

    @staticmethod
    def paged(items, query):
        per_page, page = int(query.get("per_page", 30)), int(query.get("page", 1))
        return js(200, items[(page - 1) * per_page : page * per_page])

    def get_run(self, run_id):
        return js(200, self.run) if run_id == self.run["id"] else js(404, {})

    def get_pull(self, number):
        return js(200, self.pulls[number]) if number in self.pulls else js(404, {})

    def get_artifacts(self, query):
        wanted = [a for a in self.artifacts if a["name"] == query.get("name", a["name"])]
        return js(200, {"total_count": len(wanted), "artifacts": wanted})

    def get_zip(self, artifact_id, headers):
        location = self.zip_location or f"http://127.0.0.1:{self.port}/blob/{artifact_id}"
        return 302, {"Location": location}, b""

    def post_comment(self, body):
        if self.fail_comment_post:
            return js(500, {"message": "boom"})
        item = self.add_comment(json.loads(body)["body"], created=f"2026-02-01T00:00:{self.next_comment:02d}Z")
        if self.after_comment_write:
            self.after_comment_write()
        return js(201, item)

    def patch_comment(self, comment_id, body):
        for item in self.comments:
            if item["id"] == comment_id:
                item["body"] = json.loads(body)["body"]
                if self.after_comment_write:
                    self.after_comment_write()
                return js(200, item)
        return js(404, {})

    def list_deployments(self, query):
        if self.fail_list_after_delete and self.deleted_any:
            return js(500, {"success": False})
        per_page, page = int(query["per_page"]), int(query["page"])
        chunk = [d for d in self.deployments if d["environment"] == query.get("env", d["environment"])]
        total_pages = max(1, -(-len(chunk) // per_page))
        window = chunk[(page - 1) * per_page : page * per_page]
        return js(200, {"success": True, "result": window, "result_info": {"total_pages": total_pages}})

    def delete_deployment(self, deployment_id):
        if deployment_id in self.fail_delete:
            return js(500, {"success": False})
        known = [d for d in self.deployments if d["id"] == deployment_id]
        if not known:
            return js(404, {"success": False})
        if deployment_id not in self.keep_after_delete:
            self.deployments.remove(known[0])
        self.deleted_any = True
        return js(200, {"success": True, "result": None})


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def handle_any(self):
        parsed = urllib.parse.urlsplit(self.path)
        query = dict(urllib.parse.parse_qsl(parsed.query))
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else b""
        status, headers, payload = self.server.world.handle(self.command, parsed.path, query, body, dict(self.headers))
        # A client that gave up (a deadline test) is not an error of the stub.
        with contextlib.suppress(OSError):
            self.send_response(status)
            for key, value in headers.items():
                self.send_header(key, value)
            if callable(payload):
                self.close_connection = True
                self.end_headers()
                payload(self.wfile)
                return
            declared = headers.get("Content-Length")
            if declared is None:
                self.send_header("Content-Length", str(len(payload)))
            elif declared != str(len(payload)):
                self.close_connection = True
            self.end_headers()
            self.wfile.write(payload)

    do_GET = do_POST = do_PATCH = do_DELETE = handle_any


class Base(unittest.TestCase):
    def setUp(self):
        self.world = World()
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.world = self.world
        self.world.port = self.server.server_address[1]
        self.url = f"http://127.0.0.1:{self.world.port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.sleeps = []
        patcher = mock.patch.object(util, "SLEEP", self.sleeps.append)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)

    def base_env(self, **extra):
        values = {
            "GITHUB_TOKEN": "gh-token",
            "GITHUB_REPOSITORY": REPO,
            "GITHUB_API_URL": self.url,
            "GITHUB_SERVER_URL": "https://github.com",
            "GITHUB_RUN_ID": "9000",
            "GITHUB_EVENT_NAME": "workflow_run",
            "GITHUB_REF": "refs/heads/main",
            "RUNNER_TEMP": str(self.dir),
            "CLOUDFLARE_API_TOKEN": "cf-token",
            "CLOUDFLARE_ACCOUNT_ID": ACCOUNT,
            "CLOUDFLARE_PROJECT_NAME": PROJECT,
            "CLOUDFLARE_API_BASE": self.url,
        }
        values.update(extra)
        return values

    def command(self, name, **extra):
        """Run a CLI subcommand with the given environment; returns (exit code, outputs, stdout)."""
        outputs = self.dir / f"out-{len(list(self.dir.glob('out-*')))}.txt"
        outputs.write_text("")
        values = self.base_env(GITHUB_OUTPUT=str(outputs), **extra)
        stdout = io.StringIO()
        with mock.patch.dict(os.environ, values, clear=True), contextlib.redirect_stdout(stdout):
            code = cli.main([name])
        parsed = dict(line.split("=", 1) for line in outputs.read_text().splitlines() if line)
        return code, parsed, stdout.getvalue()

    def ok(self, name, **extra):
        code, outputs, stdout = self.command(name, **extra)
        self.assertEqual(code, 0, stdout)
        return outputs

    def fails(self, name, message="", **extra):
        code, outputs, stdout = self.command(name, **extra)
        self.assertEqual(code, 1, stdout)
        self.assertIn(message, stdout)
        return outputs, stdout


class UtilTests(Base):
    def test_set_output_rejects_multiline_values(self):
        with self.assertRaises(util.PreviewError):
            util.set_output("x", "a\nb=c")

    def test_annotations_escape_newlines_and_safe_quotes_text(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            util.error("bad\n::warning::injected")
        self.assertEqual(out.getvalue().count("\n"), 1)
        self.assertNotIn("\n::warning", out.getvalue())
        self.assertEqual(util.safe("::error::x\n"), '"::error::x\\n"')
        self.assertTrue(util.safe("a" * 500).endswith('..."'))

    def test_urls_must_be_https_or_loopback_and_hide_credentials(self):
        for bad in ("http://example.com/x", "ftp://example.com", "https://user:pw@example.com/", "file:///etc/passwd"):
            with self.assertRaises(util.PreviewError, msg=bad):
                util.check_url(bad)
        util.check_url("https://example.com/x")
        util.check_url("http://127.0.0.1:5/x")
        util.check_url("http://localhost:5/x")
        util.check_url("http://[::1]:5/x")
        for bad in ("http://[::2]:5/x", "http://127.0.0.1.example.com/x"):
            with self.assertRaises(util.PreviewError, msg=bad):
                util.check_url(bad)
        self.assertEqual(util.url_label("https://h/p?token=secret#f"), "https://h/p")

    def test_a_body_shorter_than_its_declared_length_is_a_network_error_and_is_retried(self):
        calls = []

        def short(world):
            calls.append(1)
            return (200, {"Content-Length": "10"}, b"ok") if len(calls) < 3 else (200, {}, b"0123456789")

        self.world.site["/short"] = short
        response = util.request("GET", self.url + "/short")
        self.assertEqual((response.body, len(calls)), (b"0123456789", 3))
        self.world.site["/always-short"] = (200, {"Content-Length": "10"}, b"ok")
        with self.assertRaises(util.PreviewError) as caught:
            util.request("GET", self.url + "/always-short", retries=2)
        self.assertIn("IncompleteRead", str(caught.exception))
        sink = self.dir / "sunk.bin"
        with self.assertRaises(util.PreviewError):
            util.request("GET", self.url + "/always-short", retries=1, sink=str(sink))

    def test_a_response_that_outlasts_the_request_deadline_is_a_network_error(self):
        self.world.site["/slow"] = (200, {}, b"x" * 100)
        with self.assertRaises(util.PreviewError) as caught:
            util.request("GET", self.url + "/slow", retries=1, deadline_seconds=0)
        self.assertIn("TimeoutError", str(caught.exception))
        self.assertEqual(util.request("GET", self.url + "/slow", deadline_seconds=30).body, b"x" * 100)

    def stalls(self):
        release = threading.Event()
        self.addCleanup(release.set)
        return release

    def test_a_sender_that_stalls_mid_body_is_cut_at_the_deadline(self):
        release = self.stalls()

        def stalled_body(wfile):
            wfile.write(b"x" * 10)
            wfile.flush()
            release.wait(30)

        self.world.site["/stall"] = (200, {"Content-Length": "1000"}, stalled_body)
        sink = self.dir / "stalled.bin"
        for options in ({}, {"sink": str(sink)}):
            started = time.monotonic()
            with self.assertRaises(util.PreviewError) as caught:
                util.request("GET", self.url + "/stall", retries=1, timeout=60, deadline_seconds=0.5, **options)
            self.assertIn("TimeoutError", str(caught.exception))
            self.assertLess(time.monotonic() - started, 20)

    def test_a_sender_that_stalls_before_the_headers_is_cut_at_the_deadline(self):
        release = self.stalls()

        def stalled_headers(world):
            release.wait(30)
            return 200, {}, b"late"

        self.world.site["/stall-headers"] = stalled_headers
        started = time.monotonic()
        with self.assertRaises(util.PreviewError) as caught:
            util.request("GET", self.url + "/stall-headers", retries=1, timeout=60, deadline_seconds=0.5)
        self.assertIn("TimeoutError", str(caught.exception))
        self.assertLess(time.monotonic() - started, 20)

    def test_a_server_that_never_answers_the_tls_handshake_is_cut_at_the_deadline(self):
        release = self.stalls()
        listener = socket.socket()
        self.addCleanup(listener.close)
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        held = []

        def accept():
            held.append(listener.accept()[0])
            release.wait(30)
            held[0].close()

        threading.Thread(target=accept, daemon=True).start()
        started = time.monotonic()
        with self.assertRaises(util.PreviewError) as caught:
            util.request(
                "GET", f"https://127.0.0.1:{listener.getsockname()[1]}/", retries=1, timeout=60, deadline_seconds=0.5
            )
        self.assertIn("TimeoutError", str(caught.exception))
        self.assertLess(time.monotonic() - started, 20)

    def test_requests_retry_transient_statuses_and_honour_retry_after(self):
        calls = []

        def flaky(world):
            calls.append(1)
            return (503, {"Retry-After": "7"}, b"") if len(calls) < 3 else (200, {}, b"ok")

        self.world.site["/flaky"] = flaky
        response = util.request("GET", self.url + "/flaky")
        self.assertEqual((response.status, response.body, len(calls)), (200, b"ok", 3))
        self.assertEqual(self.sleeps, [7.0, 7.0])

    def test_responses_are_bounded(self):
        self.world.site["/big"] = (200, {}, b"x" * 5000)
        with self.assertRaises(util.PreviewError):
            util.request("GET", self.url + "/big", max_bytes=1000)

    def test_pagination_reads_every_page_and_refuses_to_truncate(self):
        for number in range(250):
            self.world.add_comment(f"c{number}")
        client = GitHub("t", self.url)
        self.assertEqual(len(client.comments(REPO, 12)), 250)
        with self.assertRaises(util.PreviewError):
            client.paginate(f"/repos/{REPO}/issues/12/comments", max_pages=2)

    def test_a_full_final_page_is_complete_and_only_a_further_page_is_an_overflow(self):
        for number in range(200):
            self.world.add_comment(f"c{number}")
        client = GitHub("t", self.url)
        self.assertEqual(len(client.paginate(f"/repos/{REPO}/issues/12/comments", max_pages=2)), 200)
        self.world.add_comment("one more")
        with self.assertRaises(util.PreviewError):
            client.paginate(f"/repos/{REPO}/issues/12/comments", max_pages=2)

    def test_unknown_command_is_a_usage_error(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(cli.main(["nope"]), 2)


class ResolveTests(Base):
    def setUp(self):
        super().setUp()
        self.event = self.dir / "event.json"
        self.set_event({"workflow_run": {"id": 555, "run_attempt": 1}})

    def set_event(self, payload):
        self.event.write_text(json.dumps(payload))

    def env(self, **extra):
        values = {
            "GITHUB_EVENT_PATH": str(self.event),
            "RUN_ID": "555",
            "RUN_ATTEMPT": "1",
            "BUILD_WORKFLOW_PATH": BUILD_WORKFLOW,
            "ARTIFACT_NAME": "site",
            "SKIP_AUTHORS": "renovate[bot], dependabot[bot]",
        }
        values.update(extra)
        return values

    def resolve(self, **extra):
        return self.command("resolve", **self.env(**extra))

    def assert_skip(self, reason, **extra):
        code, outputs, stdout = self.resolve(**extra)
        self.assertEqual((code, outputs.get("result")), (0, "skip"), stdout)
        self.assertIn(reason, outputs["reason"])

    def assert_refused(self, message="", **extra):
        code, outputs, stdout = self.resolve(**extra)
        self.assertEqual(code, 1, stdout)
        self.assertIn(message, stdout)
        self.assertNotIn("result", outputs)

    def test_publishes_a_verified_same_repository_run(self):
        code, out, stdout = self.resolve()
        self.assertEqual(code, 0, stdout)
        self.assertEqual(out["result"], "publish")
        self.assertEqual((out["pr-number"], out["head-sha"], out["deploy-branch"]), ("12", SHA, "pr-12"))
        self.assertEqual(out["artifact-id"], "900")
        self.assertEqual(out["run-url"], f"https://github.com/{REPO}/actions/runs/555/attempts/1")
        self.assertTrue(out["artifact-digest"].startswith("sha256:"))
        self.assertEqual(out["close-mark"], "0")

    def test_the_close_mark_is_taken_from_the_latest_close_of_the_pull_request(self):
        self.world.close_pull()
        latest = self.world.reopen_pull() - 1
        self.world.add_event("labeled")
        code, out, stdout = self.resolve()
        self.assertEqual((code, out["result"], out["close-mark"]), (0, "publish", str(latest)), stdout)

    def test_refuses_to_run_outside_a_default_branch_workflow_run(self):
        self.assert_refused("workflow_run workflow", GITHUB_EVENT_NAME="pull_request")
        self.assert_refused("default branch", GITHUB_REF="refs/heads/feature")

    def test_refuses_run_ids_that_differ_from_the_event(self):
        self.set_event({"workflow_run": {"id": 556, "run_attempt": 1}})
        self.assert_refused("differ from the workflow_run event")
        self.set_event({"workflow_run": {"id": 555, "run_attempt": 2}})
        self.assert_refused("differ from the workflow_run event")

    def test_refuses_runs_of_another_workflow(self):
        self.world.run["path"] = ".github/workflows/other.yml@refs/heads/feature"
        self.assert_refused("belongs to")
        self.world.run["path"] = BUILD_WORKFLOW
        self.world.run["workflow_id"] = 78
        self.assert_refused("not a run of the active workflow")
        self.world.run["workflow_id"] = 77
        self.world.workflow["state"] = "disabled_manually"
        self.assert_refused("not a run of the active workflow")

    def test_malformed_inputs_are_rejected_before_any_request(self):
        for extra in (
            {"RUN_ID": "5x"},
            {"RUN_ATTEMPT": "0"},
            {"BUILD_WORKFLOW_PATH": "../evil.yml"},
            {"BUILD_WORKFLOW_PATH": ".github/workflows/a b.yml"},
            {"ARTIFACT_NAME": "../x"},
            {"PR_NUMBER_HINT": "-1"},
        ):
            with self.subTest(extra=extra):
                self.assert_refused("", **extra)
        self.assertEqual(self.world.requests, [])

    def test_attempts(self):
        self.world.run["run_attempt"] = 2
        self.assert_skip("newer attempt")
        self.world.run["run_attempt"] = 1
        self.set_event({"workflow_run": {"id": 555, "run_attempt": 2}})
        self.assert_refused("differ from the workflow_run event")

    def test_quiet_skips(self):
        self.world.run["event"] = "push"
        self.assert_skip("not triggered by a pull request")
        self.world.run["event"] = "pull_request"
        self.world.run["head_repository"] = {"id": 2, "full_name": "mallory/docs"}
        self.assert_skip("fork")
        self.world.run["head_repository"] = {"id": 1, "full_name": REPO}

    def test_builds_without_a_result_for_the_current_head_are_reported_as_not_built(self):
        self.world.artifacts = []
        for conclusion in ("cancelled", "skipped", "neutral", "stale", "action_required"):
            with self.subTest(conclusion):
                self.world.run["conclusion"] = conclusion
                code, out, stdout = self.resolve()
                self.assertEqual((code, out["result"]), (0, "not-built"), stdout)
                self.assertEqual((out["pr-number"], out["head-sha"], out["close-mark"]), ("12", SHA, "0"))
                self.assertIn(conclusion, out["reason"])
                self.assertNotIn("artifact-id", out)
        self.world.run["conclusion"] = "cancelled"
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.assert_skip("head moved")
        self.world.pulls[12]["head"]["sha"] = SHA
        self.world.pulls[12]["state"] = "closed"
        self.assert_skip("not open")

    def test_incomplete_runs_are_refused(self):
        self.world.run["status"] = "in_progress"
        self.assert_refused("has not completed")

    def test_failed_builds_are_reported_without_looking_for_artifacts(self):
        for conclusion in ("failure", "timed_out"):
            self.world.run["conclusion"] = conclusion
            self.world.artifacts = []
            code, out, _ = self.resolve()
            self.assertEqual((code, out["result"]), (0, "build-failed"))
            self.assertEqual(out["head-sha"], SHA)

    def test_pull_request_state_is_checked_against_the_api(self):
        self.world.pulls[12]["state"] = "closed"
        self.assert_skip("not open")
        self.world.pulls[12]["state"] = "open"
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.assert_skip("head moved")
        self.world.pulls[12]["head"]["sha"] = SHA
        self.world.pulls[12]["head"]["repo"] = {"full_name": "mallory/docs"}
        self.assert_skip("does not come from this repository")

    def test_bot_authors_are_skipped(self):
        self.world.pulls[12]["user"]["login"] = "Renovate[bot]"
        self.assert_skip("skip list")
        self.world.pulls[12]["user"]["login"] = "alice"
        self.world.run["actor"] = {"login": "dependabot[bot]"}
        self.assert_skip("skip list")

    def test_finds_pull_requests_by_commit_when_the_run_lists_none(self):
        self.world.run["pull_requests"] = []
        self.assert_skip("no open pull request")
        self.world.commit_pulls[SHA] = [self.world.pulls[12]]
        code, out, _ = self.resolve()
        self.assertEqual((code, out["pr-number"]), (0, "12"))
        self.world.pulls[13] = World.new_pull(13, SHA)
        self.world.commit_pulls[SHA].append(self.world.pulls[13])
        self.assert_skip("several pull requests")

    def test_stale_run_listed_pull_requests_do_not_count_toward_ambiguity(self):
        self.world.run["pull_requests"] = [{"number": 12}, {"number": 13}, {"number": 14}, {"number": 15}]
        self.world.pulls[13] = World.new_pull(13, SHA, state="closed")
        self.world.pulls[14] = World.new_pull(14, NEW_SHA)
        self.world.pulls[15] = World.new_pull(15, SHA)
        self.world.pulls[15]["head"]["repo"] = {"full_name": "mallory/docs"}
        code, out, stdout = self.resolve()
        self.assertEqual((code, out["result"], out["pr-number"]), (0, "publish", "12"), stdout)
        self.world.pulls[14]["head"]["sha"] = SHA
        self.assert_skip("several pull requests")
        self.world.pulls[14]["state"] = "closed"
        self.world.pulls[12]["state"] = "closed"
        self.world.commit_pulls[SHA] = [self.world.pulls[14], World.new_pull(16, SHA)]
        self.world.pulls[16] = self.world.commit_pulls[SHA][1]
        code, out, stdout = self.resolve()
        self.assertEqual((code, out["pr-number"]), (0, "16"), stdout)

    def test_hint_must_be_a_pull_request_of_the_run(self):
        self.assert_refused("not a pull request of this run", PR_NUMBER_HINT="99")
        code, out, _ = self.resolve(PR_NUMBER_HINT="12")
        self.assertEqual((code, out["pr-number"]), (0, "12"))

    def test_artifact_must_exist_unexpired_and_belong_to_the_run(self):
        self.world.artifacts = []
        code, out, _ = self.resolve()
        self.assertEqual((code, out["result"]), (0, "unavailable"))
        self.world.artifacts = [self.world.new_artifact(900, expired=True)]
        self.assertEqual(self.resolve()[1]["result"], "unavailable")
        self.world.artifacts = [self.world.new_artifact(900), self.world.new_artifact(901)]
        self.assert_refused("2 artifacts named")
        for label, artifact in {
            "other run": self.world.new_artifact(900, run_id=556),
            "other commit": self.world.new_artifact(900, sha=NEW_SHA),
            "no digest": self.world.new_artifact(900, digest=None),
            "bad digest": self.world.new_artifact(900, digest="md5:abc"),
            "empty": self.world.new_artifact(900, size_in_bytes=0),
            "too large": self.world.new_artifact(900, size_in_bytes=10**12),
        }.items():
            with self.subTest(label):
                self.world.artifacts = [artifact]
                self.assert_refused("")
        other_repo = self.world.new_artifact(900)
        other_repo["workflow_run"]["head_repository_id"] = 2
        self.world.artifacts = [other_repo]
        self.assert_refused("does not belong")


class ArchiveTests(Base):
    def limits(self, **overrides):
        values = {
            "max_files": 100,
            "max_file_bytes": 10_000,
            "max_total_bytes": 100_000,
            "required_files": ["index.html"],
        }
        values.update(overrides)
        return archive.Limits(**values)

    def extract(self, data, **overrides):
        zip_path = self.dir / "in.zip"
        zip_path.write_bytes(data)
        out = self.dir / "site"
        if out.exists():
            import shutil

            shutil.rmtree(out)
        return archive.extract(str(zip_path), str(out), self.limits(**overrides))

    def rejects(self, data, message="", **overrides):
        with self.assertRaises(util.PreviewError) as caught:
            self.extract(data, **overrides)
        self.assertIn(message, str(caught.exception))

    def test_extracts_a_normal_site_with_a_manifest(self):
        entries = self.extract(make_zip(GOOD_SITE))
        self.assertEqual([e["path"] for e in entries], ["assets/app.css", "index.html"])
        self.assertEqual(entries[1]["sha256"], hashlib.sha256(GOOD_SITE["index.html"]).hexdigest())
        archive.write_manifest(str(self.dir), entries, {"x": 1})
        manifest = json.loads((self.dir / "manifest.json").read_text())
        self.assertEqual((manifest["file_count"], manifest["source"]), (2, {"x": 1}))

    def test_a_file_listing_too_large_for_the_deploy_check_fails_when_staging(self):
        entries = [{"path": f"{number:08d}/" + "a" * 900, "size": 0, "sha256": "0" * 64} for number in range(20000)]
        with self.assertRaises(util.PreviewError) as caught:
            archive.write_manifest(str(self.dir), entries, {})
        self.assertIn("file listing", str(caught.exception))
        self.assertFalse((self.dir / "manifest.json").exists())

    def test_rejects_unsafe_paths(self):
        for name in (
            "../evil.html",
            "a/../../evil.html",
            "/abs.html",
            "a\\b.html",
            "C:/x.html",
            "a//b.html",
            "./a.html",
        ):
            with self.subTest(name):
                info = zip_info("placeholder.html")
                info.filename = name
                self.rejects(make_zip({"index.html": b"x"}, [(info, b"x")]))
        self.rejects(make_zip({"index.html": b"x", "a\x07b.html": b"x"}), "control character")
        self.rejects(make_zip({"index.html": b"x", "a" * 300 + ".html": b"x"}), "too long")

    def test_rejects_links_and_special_files(self):
        link = zip_info("link.html", stat.S_IFLNK | 0o777)
        self.rejects(make_zip(GOOD_SITE, [(link, b"/etc/passwd")]), "link or special")
        fifo = zip_info("pipe.html", stat.S_IFIFO | 0o644)
        self.rejects(make_zip(GOOD_SITE, [(fifo, b"")]), "link or special")

    def test_rejects_duplicates_collisions_and_file_directory_conflicts(self):
        self.rejects(make_zip(GOOD_SITE, [(zip_info("index.html"), b"y")]), "duplicate")
        self.rejects(make_zip({"index.html": b"x", "A.html": b"1", "a.html": b"2"}), "case-colliding")
        self.rejects(
            make_zip({"index.html": b"x", "docs": b"1", "docs/page.html": b"2"}), "both a file and a directory"
        )

    def test_rejects_unsupported_compression_and_corrupt_archives(self):
        data = make_zip(GOOD_SITE, compression=zipfile.ZIP_BZIP2)
        self.rejects(data, "unsupported compression")
        self.rejects(b"not a zip", "not a valid archive")
        broken = bytearray(make_zip({"index.html": b"hello world" * 50}))
        broken[40] ^= 0xFF
        self.rejects(bytes(broken), "")

    def test_rejects_encrypted_entries(self):
        data = bytearray(make_zip({"index.html": b"x", "secret.html": b"x"}))
        position = data.rfind(b"PK\x01\x02")
        data[position + 8] |= 0x1
        self.rejects(bytes(data), "encrypted")

    def test_rejects_headers_that_understate_the_size(self):
        data = bytearray(make_zip({"index.html": b"hello world" * 100}))
        position = data.rfind(b"PK\x01\x02")
        data[position + 24 : position + 28] = struct.pack("<I", 5)
        self.rejects(bytes(data), "")

    def test_enforces_limits(self):
        many = {f"p{n}.html": b"x" for n in range(5)}
        many["index.html"] = b"x"
        self.rejects(make_zip(many), "more than 3 files", max_files=3)
        self.rejects(make_zip({"index.html": b"x" * 600}), "larger than 500", max_file_bytes=500)
        self.rejects(make_zip({"index.html": b"x" * 400, "b.html": b"x" * 400}), "more than 700", max_total_bytes=700)
        self.rejects(make_zip({}), "no files")

    def test_requires_the_configured_files(self):
        self.rejects(make_zip({"other.html": b"x"}), "required file")
        self.rejects(make_zip({"other.html": b"x"}), "path traversal", required_files=["../x"])
        self.extract(make_zip({"other.html": b"x"}), required_files=[])

    def test_rejects_deployment_configuration_anywhere_in_the_tree(self):
        names = [
            "_worker.js",
            "_routes.json",
            "_headers",
            "_redirects",
            "sub/_headers",
            "SUB/_Redirects",
            "wrangler.toml",
            "wrangler.json",
            "wrangler.jsonc",
            ".assetsignore",
            ".dev.vars",
            ".dev.vars.production",
            ".env",
            ".env.local",
            ".git/config",
            "node_modules/x/index.html",
            "functions/api/hello.js",
            "functions/index.ts",
            "functions/x.wasm",
        ]
        for name in names:
            with self.subTest(name):
                self.rejects(make_zip({"index.html": b"x", name: b"x"}), "must not be deployed")

    def test_allows_look_alike_names_and_functions_docs(self):
        files = {
            "index.html": b"x",
            "docs/headers.html": b"x",
            "functions/index.html": b"docs about functions",
            ".well-known/x.txt": b"x",
        }
        self.assertEqual(len(self.extract(make_zip(files))), 4)

    def test_staged_tree_is_rechecked_against_its_manifest_and_identity(self):
        source = {"run_id": 1, "head_sha": SHA}
        stage = self.dir / "stage"
        entries = archive.extract(str(self.write_zip(make_zip(GOOD_SITE))), str(stage / "site"), self.limits())
        archive.write_manifest(str(stage), entries, source)
        archive.check_stage(str(stage), self.limits(), source)
        with self.assertRaises(util.PreviewError):
            archive.check_stage(str(stage), self.limits(), {"run_id": 2, "head_sha": SHA})
        (stage / "site" / "index.html").write_text("tampered")
        with self.assertRaises(util.PreviewError) as caught:
            archive.check_stage(str(stage), self.limits(), source)
        self.assertIn("differs from its manifest", str(caught.exception))
        (stage / "site" / "index.html").write_bytes(GOOD_SITE["index.html"])
        (stage / "site" / "_headers").write_text("/*\n  X: y")
        with self.assertRaises(util.PreviewError):
            archive.check_stage(str(stage), self.limits(), source)
        (stage / "site" / "_headers").unlink()
        (stage / "extra.txt").write_text("x")
        with self.assertRaises(util.PreviewError) as caught:
            archive.check_stage(str(stage), self.limits(), source)
        self.assertIn("exactly site/ and manifest.json", str(caught.exception))

    def test_staged_symlinks_are_rejected_when_the_platform_has_them(self):
        stage = self.dir / "stage"
        entries = archive.extract(str(self.write_zip(make_zip(GOOD_SITE))), str(stage / "site"), self.limits())
        archive.write_manifest(str(stage), entries, {})
        try:
            os.symlink(str(self.dir / "outside"), str(stage / "site" / "link"))
        except (OSError, NotImplementedError):
            self.skipTest("symlinks are not available")
        with self.assertRaises(util.PreviewError):
            archive.check_stage(str(stage), self.limits(), {})

    def write_zip(self, data):
        path = self.dir / "in.zip"
        path.write_bytes(data)
        return path


class DownloadTests(Base):
    def download(self, digest=None, size=None, artifact_id=900):
        data = self.world.zips[artifact_id]
        digest = digest or "sha256:" + hashlib.sha256(data).hexdigest()
        dest = str(self.dir / "artifact.zip")
        archive.download_artifact(self.url, "gh-token", REPO, artifact_id, dest, digest, size or len(data))
        return dest

    def test_downloads_and_verifies_the_digest_without_leaking_credentials(self):
        dest = self.download()
        self.assertEqual(Path(dest).read_bytes(), self.world.zips[900])
        calls = {path: headers for method, path, headers in self.world.requests}
        self.assertIn("Authorization", calls[f"/repos/{REPO}/actions/artifacts/900/zip"])
        self.assertNotIn("Authorization", calls["/blob/900"])

    def test_rejects_a_digest_mismatch(self):
        with self.assertRaises(util.PreviewError) as caught:
            self.download(digest="sha256:" + "0" * 64)
        self.assertIn("digest", str(caught.exception))
        with self.assertRaises(util.PreviewError):
            self.download(digest="sha256:short")

    def test_rejects_downloads_larger_than_announced(self):
        with self.assertRaises(util.PreviewError) as caught:
            self.download(size=10)
        self.assertIn("larger than", str(caught.exception))

    def test_rejects_insecure_or_foreign_redirects(self):
        for location in ("http://evil.example/x.zip", "https://user:pw@evil.example/x.zip", ""):
            self.world.zip_location = location or None
            if not location:
                self.world.zip_location = "ftp://evil.example/x"
            with self.subTest(location), self.assertRaises(util.PreviewError):
                self.download()

    def test_stage_command_builds_the_site_and_manifest(self):
        stage = self.dir / "stage"
        digest = self.world.artifacts[0]["digest"]
        env = {
            "RUN_ID": "555",
            "RUN_ATTEMPT": "1",
            "ARTIFACT_ID": "900",
            "ARTIFACT_DIGEST": digest,
            "ARTIFACT_SIZE": str(self.world.artifacts[0]["size_in_bytes"]),
            "HEAD_SHA": SHA,
            "PR_NUMBER": "12",
            "STAGE_DIR": str(stage),
            "REQUIRED_FILES": "index.html",
        }
        self.ok("stage", **env)
        self.assertTrue((stage / "site" / "index.html").is_file())
        manifest = json.loads((stage / "manifest.json").read_text())
        self.assertEqual(manifest["source"]["artifact_digest"], digest)
        self.assertFalse((self.dir / "preview-download" / "artifact.zip").exists())
        self.world.zips[900] = make_zip({"index.html": b"x", "_worker.js": b"x"})
        self.world.artifacts = [self.world.new_artifact(900)]
        env.update(
            ARTIFACT_DIGEST=self.world.artifacts[0]["digest"],
            ARTIFACT_SIZE=str(self.world.artifacts[0]["size_in_bytes"]),
            STAGE_DIR=str(self.dir / "stage2"),
        )
        self.fails("stage", "must not be deployed", **env)


class CloudflareTests(Base):
    def client(self, **overrides):
        values = {"token": "cf", "account_id": ACCOUNT, "project": PROJECT, "api_base": self.url}
        values.update(overrides)
        return cloudflare.Cloudflare(**values)

    def test_construction_validates_credentials_and_endpoint(self):
        with self.assertRaises(util.PreviewError):
            self.client(token="")
        with self.assertRaises(util.PreviewError):
            self.client(account_id="nope")
        with self.assertRaises(util.PreviewError):
            self.client(project="Bad_Name")
        with self.assertRaises(util.PreviewError):
            self.client(api_base="https://api.example.com/client/v4")
        self.client(api_base=None)

    def test_project_must_be_a_direct_upload_preview_project(self):
        project = self.client().check_project(12)
        self.assertEqual((project.name, project.subdomain), (PROJECT, SUBDOMAIN))
        cases = {
            "git connected": {"source": {"type": "github"}},
            "custom domain": {"domains": [SUBDOMAIN, "docs.example.com"]},
            "production branch": {"production_branch": "pr-12"},
            "other name": {"name": "other"},
            "odd subdomain": {"subdomain": "evil.example.com"},
        }
        for label, change in cases.items():
            with self.subTest(label):
                self.world.cf_project = dict(self.world.cf_project, **change)
                with self.assertRaises(util.PreviewError):
                    self.client().check_project(12)
                self.world.cf_project = World().cf_project

    def test_confirm_finds_the_new_deployment_through_the_api(self):
        self.world.add_deployment(1, "pr-12", "c" * 40)
        self.world.add_deployment(2, "pr-12", SHA, hash8="1234abcd")
        self.world.add_deployment(3, "pr-13", SHA)
        self.world.add_deployment(4, "pr-12", SHA, env="production")
        client = self.client()
        found = client.confirm_deployment(client.check_project(), 12, SHA)
        self.assertEqual(found["url"], f"https://1234abcd.{SUBDOMAIN}")
        client.confirm_deployment(client.check_project(), 12, SHA, f"https://1234abcd.{SUBDOMAIN}/")
        with self.assertRaises(util.PreviewError):
            client.confirm_deployment(client.check_project(), 12, SHA, f"https://ffffffff.{SUBDOMAIN}")

    def test_confirm_retries_then_fails_when_nothing_matches(self):
        client = self.client()
        with self.assertRaises(util.PreviewError):
            client.confirm_deployment(client.check_project(), 12, SHA, attempts=3)
        self.assertEqual(len(self.sleeps), 2)

    def test_confirm_rejects_functions_failed_stages_and_odd_urls(self):
        client = self.client()
        for label, extra in {
            "functions": {"uses_functions": True},
            "failed": {"latest_stage": {"name": "deploy", "status": "failure"}},
            "url": {"url": "https://evil.example.com"},
        }.items():
            with self.subTest(label):
                self.world.deployments = []
                self.world.add_deployment(5, "pr-12", SHA, **extra)
                with self.assertRaises(util.PreviewError):
                    client.confirm_deployment(client.check_project(), 12, SHA, attempts=1)

    def test_cleanup_deletes_only_the_exact_preview_branch_across_all_pages(self):
        for number in range(1, 31):
            self.world.add_deployment(number, "pr-12", f"{number:040x}")
        self.world.add_deployment(100, "pr-123", SHA)
        self.world.add_deployment(101, "pr-1", SHA)
        self.world.add_deployment(102, "main", SHA)
        self.world.add_deployment(103, "pr-12", SHA, env="production")
        self.world.add_deployment(104, "pr-12", SHA, project="other-project")
        client = self.client()
        summary = client.cleanup_branch(client.check_project(), 12)
        self.assertEqual(
            (summary["found"], summary["deleted"], summary["failed"], summary["remaining"]), (30, 30, 0, 0)
        )
        left = {d["id"] for d in self.world.deployments}
        self.assertEqual(left, {uid(n) for n in (100, 101, 102, 103, 104)})
        deletes = [path for method, path, _ in self.world.requests if method == "DELETE"]
        self.assertEqual(len(deletes), 30)

    def test_cleanup_reports_failures_and_deployments_that_stay(self):
        self.world.add_deployment(1, "pr-12", SHA)
        self.world.add_deployment(2, "pr-12", SHA)
        self.world.add_deployment(3, "pr-12", SHA)
        self.world.fail_delete.add(uid(1))
        self.world.keep_after_delete.add(uid(2))
        client = self.client()
        summary = client.cleanup_branch(client.check_project(), 12)
        self.assertEqual((summary["failed"], summary["deleted"], summary["remaining"]), (1, 2, 2))

    def test_cleanup_keeps_the_deleted_urls_when_the_final_listing_fails(self):
        self.world.add_deployment(1, "pr-12", SHA)
        self.world.fail_list_after_delete = True
        client = self.client()
        summary = client.cleanup_branch(client.check_project(), 12)
        self.assertEqual(
            (summary["deleted"], summary["verified"], summary["urls"]), (1, False, [f"https://00000001.{SUBDOMAIN}"])
        )

    def test_cleanup_treats_an_already_gone_deployment_as_done(self):
        item = self.world.add_deployment(1, "pr-12", SHA)
        client = self.client()
        self.assertEqual(client.delete_deployment(item["id"]), "deleted")
        self.assertEqual(client.delete_deployment(item["id"]), "gone")
        with self.assertRaises(util.PreviewError):
            client.delete_deployment("../../projects/x")

    def test_removed_urls_are_probed_without_failing_the_run(self):
        self.assertEqual(cloudflare.probe_gone(["https://example.com", f"{self.url}/x"]), 0)

    def test_the_probe_requests_eligible_urls_and_survives_errors(self):
        eligible = [f"https://1234abcd.{SUBDOMAIN}", f"https://pr-12.{SUBDOMAIN}", f"https://5678abcd.{SUBDOMAIN}"]
        seen = []

        def answer(method, url, **kwargs):
            seen.append(url)
            if url.startswith("https://1234abcd"):
                return util.Response(200, {}, b"")
            if url.startswith("https://pr-12"):
                raise util.PreviewError("network error")
            return util.Response(404, {}, b"")

        with mock.patch.object(util, "request", answer), contextlib.redirect_stdout(io.StringIO()) as out:
            still = cloudflare.probe_gone(["https://example.com", "http://x.pages.dev", *eligible])
        self.assertEqual(seen, eligible)
        self.assertEqual(still, 1)
        self.assertIn("still answers", out.getvalue())


class CommentTests(Base):
    def cfg(self, **overrides):
        values = {"marker": MARKER, "author": "github-actions[bot]", "title": "Documentation preview"}
        values.update(overrides)
        return comment.CommentConfig(**values)

    def ready(self, sha=SHA, mark="0"):
        return self.ready_full(sha, mark)[0]

    def ready_full(self, sha=SHA, mark="0"):
        return comment.update_comment(
            GitHub("t", self.url), REPO, 12, self.cfg(), "ready", sha, f"https://1234abcd.{SUBDOMAIN}",
            f"https://github.com/{REPO}/actions/runs/555/attempts/1", f"https://github.com/{REPO}/actions/runs/9000",
            close_mark=mark,
        )  # fmt: skip

    def update(self, state, sha="", **extra):
        extra.setdefault("close_mark", "0")
        return comment.update_comment(GitHub("t", self.url), REPO, 12, self.cfg(), state, sha, **extra)

    def meta(self, item):
        return comment.parse_meta(item["body"])

    def test_body_carries_url_full_sha_and_links(self):
        body = comment.build_body(
            MARKER, "Documentation preview", "ready", SHA, f"https://1234abcd.{SUBDOMAIN}",
            f"https://github.com/{REPO}/actions/runs/555/attempts/1", close_mark="7",
        )  # fmt: skip
        lines = body.split("\n")
        self.assertEqual(lines[0], MARKER)
        self.assertEqual(lines[1], f"<!-- preview-meta sha={SHA} state=ready close=7 -->")
        self.assertIn(f"https://1234abcd.{SUBDOMAIN}", body)
        self.assertIn(SHA, body)
        self.assertIn("[build run]", body)
        self.assertEqual(comment.parse_meta(body), (SHA, "ready"))
        self.assertEqual(comment.parse_close_mark(body), "7")
        self.assertEqual(comment.parse_close_mark(comment.build_body(MARKER, "Preview", "pending", SHA)), "")

    def test_body_rejects_unvalidated_values(self):
        bad = [
            {"marker": "<!-- x -->\n@everyone"},
            {"marker": "plain"},
            {"title": "x\n@everyone"},
            {"title": "<script>"},
            {"url": "https://evil.example.com"},
            {"url": f"https://1234abcd.{SUBDOMAIN}/path"},
            {"url": f"https://1234abcd.{SUBDOMAIN})[x](http://evil"},
            {"sha": "abc"},
            {"build": "https://evil.example.com/x"},
            {"state": "unknown"},
            {"close": ""},
            {"close": "7 -->"},
            {"close": "-1"},
        ]
        for case in bad:
            with self.subTest(case), self.assertRaises(util.PreviewError):
                comment.build_body(
                    case.get("marker", MARKER), case.get("title", "Preview"), case.get("state", "ready"),
                    case.get("sha", SHA), case.get("url", f"https://1234abcd.{SUBDOMAIN}"), case.get("build", ""),
                    close_mark=case.get("close", "0"),
                )  # fmt: skip
        with self.assertRaises(util.PreviewError):
            comment.build_body(MARKER, "Preview", "ready", "", f"https://1234abcd.{SUBDOMAIN}", close_mark="0")

    def test_only_bot_comments_with_the_marker_on_the_first_line_are_owned(self):
        cfg = self.cfg()
        body = MARKER + "\ntext"
        cases = {
            True: [{"user": BOT, "body": body}, {"user": BOT, "body": MARKER + "\r\ntext"}],
            False: [
                {"user": {"login": "alice", "type": "User"}, "body": body},
                {"user": {"login": "github-actions[bot]", "type": "User"}, "body": body},
                {"user": {"login": "other[bot]", "type": "Bot"}, "body": body},
                {"user": BOT, "body": "quote\n" + body},
                {"user": BOT, "body": "> " + MARKER},
                {"user": BOT, "body": MARKER + " extra"},
                {"user": None, "body": body},
                {"user": BOT, "body": None},
            ],
        }
        for expected, items in cases.items():
            for item in items:
                self.assertEqual(comment.is_owned(item, cfg), expected, item)

    def test_creates_once_then_updates_idempotently(self):
        self.assertEqual(self.ready(), "created")
        self.assertEqual(self.ready(), "unchanged")
        self.assertEqual(len(self.world.comments), 1)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
        posts = [r for r in self.world.requests if r[0] == "POST"]
        patches = [r for r in self.world.requests if r[0] == "PATCH"]
        self.assertEqual((len(posts), len(patches)), (1, 0))

    def test_finds_the_marker_comment_on_a_later_page_and_ignores_lookalikes(self):
        for number in range(130):
            self.world.add_comment(f"noise {number}", user={"login": "bob", "type": "User"})
        self.world.add_comment(
            MARKER + "\nspoof", user={"login": "mallory", "type": "User"}, created="2025-01-01T00:00:00Z"
        )
        genuine = self.world.add_comment(MARKER + "\nold", created="2026-01-01T00:00:00Z")
        self.assertEqual(self.ready(), "updated")
        self.assertIn(SHA, genuine["body"])
        spoof = next(c for c in self.world.comments if c["user"]["login"] == "mallory")
        self.assertEqual(spoof["body"], MARKER + "\nspoof")
        self.assertEqual(len(self.world.comments), 132)

    def test_updates_the_oldest_of_several_bot_comments(self):
        first = self.world.add_comment(MARKER + "\na", created="2026-01-01T00:00:01Z")
        second = self.world.add_comment(MARKER + "\nb", created="2026-01-01T00:00:02Z")
        self.ready()
        self.assertIn(SHA, first["body"])
        self.assertEqual(second["body"], MARKER + "\nb")

    def test_non_ready_states_only_update_an_existing_comment(self):
        for state in ("failed", "build-failed", "unavailable", "pending"):
            self.assertEqual(self.update(state, SHA), ("skipped", "none"), state)
        self.assertEqual(self.world.comments, [])
        self.ready()
        self.update("build-failed", SHA)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "build-failed"))
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_a_publisher_for_an_old_head_withdraws_the_stale_preview_instead_of_writing(self):
        self.ready()
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.assertEqual(self.ready(), "updated")
        self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "pending"))
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_a_late_stale_publisher_does_not_overwrite_a_newer_result(self):
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.assertEqual(self.ready(NEW_SHA), "created")
        self.assertEqual(self.ready(SHA), "unchanged")
        self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "ready"))

    def test_a_stale_publisher_creates_nothing(self):
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.assertEqual(self.ready(), "skipped")
        self.assertEqual(self.world.comments, [])

    def test_closed_pull_requests_get_a_closed_note_but_no_new_comment(self):
        self.world.pulls[12]["state"] = "closed"
        self.assertEqual(self.ready(), "skipped")
        self.world.pulls[12]["state"] = "open"
        self.ready()
        self.world.pulls[12]["state"] = "closed"
        self.assertEqual(self.ready(), "updated")
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "closed"))

    def test_the_head_moving_while_writing_withdraws_the_new_comment(self):
        def move():
            self.world.after_comment_write = None
            self.world.pulls[12]["head"]["sha"] = NEW_SHA

        self.world.after_comment_write = move
        self.ready()
        self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "pending"))

    def test_closing_while_writing_leaves_a_closed_note(self):
        def close():
            self.world.after_comment_write = None
            self.world.pulls[12]["state"] = "closed"

        self.world.after_comment_write = close
        self.ready()
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "closed"))

    def test_creating_is_not_retried_after_a_server_error(self):
        self.world.fail_comment_post = True
        with self.assertRaises(util.PreviewError):
            self.ready()
        self.assertEqual(len([r for r in self.world.requests if r[0] == "POST"]), 1)

    def test_closed_and_reopened_notes(self):
        self.ready()
        self.assertEqual(self.update("closed"), ("skipped", "none"))
        self.world.pulls[12]["state"] = "closed"
        self.assertEqual(self.update("cleanup-failed"), ("updated", "cleanup-failed"))
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "cleanup-failed"))
        self.world.pulls[12]["state"] = "open"
        self.assertEqual(self.update("pending"), ("updated", "pending"))
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))

    def test_the_effective_state_says_what_the_comment_ended_up_as(self):
        self.assertEqual(self.ready_full(), ("created", "ready"))
        self.assertEqual(self.ready_full(), ("unchanged", "ready"))
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.assertEqual(self.ready_full(), ("updated", "superseded"))
        self.world.pulls[12]["state"] = "closed"
        self.assertEqual(self.ready_full(NEW_SHA), ("updated", "closed"))
        self.assertEqual(self.update("pending")[1], "closed")

    def test_closing_while_writing_reports_a_closed_result_not_ready(self):
        def close():
            self.world.after_comment_write = None
            self.world.pulls[12]["state"] = "closed"

        self.world.after_comment_write = close
        self.assertEqual(self.ready_full(), ("updated", "closed"))
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_a_publisher_that_only_sees_the_closed_pull_request_never_claims_removal(self):
        self.ready()
        self.world.pulls[12]["state"] = "closed"
        self.assertEqual(self.ready_full(), ("updated", "closed"))
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "closed"))
        self.assertNotIn("removed", self.world.comments[0]["body"])

    def test_a_publisher_never_replaces_a_cleanup_result(self):
        self.ready()
        self.world.pulls[12]["state"] = "closed"
        for result in ("cleanup-failed", "removed"):
            self.update(result)
            self.assertEqual(self.ready_full(), ("unchanged", "closed"))
            self.assertEqual(self.update("closed"), ("unchanged", "closed"))
            self.assertEqual(self.meta(self.world.comments[0]), ("none", result))
        self.assertIn("was removed", self.world.comments[0]["body"])

    def test_a_reopen_only_replaces_a_closed_note(self):
        client, cfg = GitHub("t", self.url), self.cfg()
        self.ready()
        self.world.pulls[12]["state"] = "closed"
        self.update("cleanup-failed")
        self.world.pulls[12]["state"] = "open"
        self.assertEqual(comment.reopen_comment(client, REPO, 12, cfg, ""), ("updated", "pending"))
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))
        self.assertEqual(self.ready(), "updated")
        self.assertEqual(comment.reopen_comment(client, REPO, 12, cfg, ""), ("unchanged", "none"))
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
        self.world.pulls[12]["state"] = "closed"
        self.assertEqual(comment.reopen_comment(client, REPO, 12, cfg, ""), ("skipped", "none"))

    def test_a_cleanup_that_overlapped_a_reopen_withdraws_only_the_deleted_preview(self):
        client, cfg = GitHub("t", self.url), self.cfg()
        gone = [f"https://1234abcd.{SUBDOMAIN}"]
        self.assertEqual(comment.retract_removed(client, REPO, 12, cfg, gone, ""), ("skipped", "none"))
        self.ready()
        self.assertEqual(comment.retract_removed(client, REPO, 12, cfg, [f"https://ffffffff.{SUBDOMAIN}"], ""),
                         ("unchanged", "none"))  # fmt: skip
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
        self.assertEqual(comment.retract_removed(client, REPO, 12, cfg, gone, ""), ("updated", "pending"))
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_removed_url_lists_are_validated(self):
        parsed = comment.parse_removed_urls(
            f"https://1234abcd.{SUBDOMAIN}/ https://1234abcd.{SUBDOMAIN} http://x.pages.dev https://evil.example.com"
            " javascript:alert(1)"
        )
        self.assertEqual(parsed, [f"https://1234abcd.{SUBDOMAIN}"])

    def test_job_results_map_to_comment_states(self):
        ok = {"resolve": "publish", "stage": "success", "deploy": "success", "verify": "success"}
        self.assertEqual(comment.derive_state(ok, "https://x"), "ready")
        self.assertEqual(comment.derive_state(ok, ""), "failed")
        self.assertEqual(comment.derive_state(dict(ok, verify="failure"), "https://x"), "failed")
        self.assertEqual(comment.derive_state(dict(ok, stage="failure", deploy="skipped"), ""), "failed")
        self.assertIsNone(comment.derive_state(dict(ok, deploy="cancelled"), ""))
        self.assertEqual(comment.derive_state({"resolve": "build-failed"}, ""), "build-failed")
        self.assertEqual(comment.derive_state({"resolve": "unavailable"}, ""), "unavailable")
        self.assertIsNone(comment.derive_state({"resolve": "skip"}, ""))
        self.assertIsNone(comment.derive_state({}, ""))

    def comment_env(self, **extra):
        values = {
            "PR_NUMBER": "12",
            "HEAD_SHA": SHA,
            "PREVIEW_COMMENT_MARKER": MARKER,
            "COMMENT_TITLE": "Documentation preview",
            "RESOLVE_RESULT": "publish",
            "STAGE_RESULT": "success",
            "DEPLOY_RESULT": "success",
            "VERIFY_RESULT": "success",
            "DEPLOY_OUTCOME": "deployed",
            "PREVIEW_URL": f"https://1234abcd.{SUBDOMAIN}",
            "BUILD_URL": f"https://github.com/{REPO}/actions/runs/555/attempts/1",
            "CLOSE_MARK": "0",
        }
        values.update(extra)
        return values

    def test_comment_command_publishes_ready_and_fails_the_run_for_failures(self):
        out = self.ok("comment", **self.comment_env())
        self.assertEqual(
            (out["state"], out["comment-sha"], out["preview-url"]), ("ready", SHA, f"https://1234abcd.{SUBDOMAIN}")
        )
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
        out, _ = self.fails("comment", "not published", **self.comment_env(VERIFY_RESULT="failure"))
        self.assertEqual((out["state"], out["comment-sha"]), ("failed", SHA))
        self.assertNotIn("preview-url", out)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "failed"))
        self.fails("comment", "unavailable", **self.comment_env(RESOLVE_RESULT="unavailable"))
        self.ok("comment", **self.comment_env(RESOLVE_RESULT="build-failed"))
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "build-failed"))
        out = self.ok("comment", **self.comment_env(DEPLOY_RESULT="cancelled"))
        self.assertEqual(out["state"], "none")

    def test_comment_command_exports_the_comment_as_github_shows_it(self):
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        out = self.ok("comment", **self.comment_env())
        self.assertEqual((out["state"], out["comment-sha"]), ("none", ""))
        self.assertNotIn("preview-url", out)
        self.assertEqual(self.world.comments, [])
        self.world.pulls[12]["head"]["sha"] = SHA
        out = self.ok("comment", **self.comment_env(HEAD_SHA=SHA))
        self.assertEqual((out["state"], out["preview-url"]), ("ready", f"https://1234abcd.{SUBDOMAIN}"))
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        out = self.ok("comment", **self.comment_env())
        self.assertEqual((out["state"], out["comment-sha"]), ("pending", NEW_SHA))
        self.assertNotIn("preview-url", out)
        self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "pending"))

    def test_an_older_run_never_exports_the_url_of_a_newer_ready_comment(self):
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.assertEqual(self.ready(NEW_SHA), "created")
        out = self.ok("comment", **self.comment_env())
        self.assertEqual((out["state"], out["comment-sha"]), ("ready", NEW_SHA))
        self.assertNotIn("preview-url", out)
        self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "ready"))
        # The newer run itself, once it is the same commit and preview, does export it.
        out = self.ok("comment", **self.comment_env(HEAD_SHA=NEW_SHA))
        self.assertEqual(out["preview-url"], f"https://1234abcd.{SUBDOMAIN}")

    def test_a_closed_pull_request_reports_its_actual_comment_state(self):
        self.ready()
        self.world.close_pull()
        out = self.ok("comment", **self.comment_env(CLOSE_MARK=str(self.world.next_event)))
        self.assertEqual((out["state"], out["comment-sha"]), ("closed", ""))
        self.assertNotIn("preview-url", out)
        self.update("removed")
        out = self.ok("comment", **self.comment_env(CLOSE_MARK=str(self.world.next_event)))
        self.assertEqual(out["state"], "removed")

    def test_comment_command_keeps_the_comment_honest_when_nothing_was_deployed(self):
        self.ok("comment", **self.comment_env())
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        self.ok("comment", **self.comment_env(DEPLOY_OUTCOME="superseded", PREVIEW_URL="", VERIFY_RESULT="skipped"))
        self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "pending"))
        self.world.pulls[12]["state"] = "closed"
        self.ok("comment", **self.comment_env(DEPLOY_OUTCOME="closed", PREVIEW_URL="", VERIFY_RESULT="skipped"))
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "removed"))

    def test_comment_command_reports_a_failed_cleanup_and_fails_the_run(self):
        self.ok("comment", **self.comment_env())
        self.world.pulls[12]["state"] = "closed"
        skipped = self.comment_env(DEPLOY_OUTCOME="cleanup-failed", PREVIEW_URL="", VERIFY_RESULT="skipped")
        out, _ = self.fails("comment", "could not all be removed", **skipped)
        self.assertEqual(out["state"], "cleanup-failed")
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "cleanup-failed"))
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])
        self.world.pulls[12]["state"] = "open"
        out, _ = self.fails("comment", "could not all be removed", **skipped)
        self.assertEqual((out["state"], out["comment-sha"]), ("pending", SHA))

    def test_a_late_cleanup_failure_never_replaces_a_removal_recorded_for_the_same_close(self):
        env = {"PR_NUMBER": "12", "PREVIEW_COMMENT_MARKER": MARKER}
        self.ok("comment", **self.comment_env())
        self.world.close_pull()
        done = {"CLEANUP_ACTION": "closed", "CLEANUP_RESULT": "success", "CLEANUP_OUTCOME": "removed"}
        self.ok("finalize-comment", **done, **env)
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "removed"))
        late = self.comment_env(DEPLOY_OUTCOME="cleanup-failed", PREVIEW_URL="", VERIFY_RESULT="skipped")
        out, _ = self.fails("comment", "could not all be removed", **late)
        self.assertEqual(out["state"], "removed")
        self.ok("finalize-comment", CLEANUP_ACTION="closed", CLEANUP_RESULT="failure", **env)
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "removed"))
        # A failure for a later close is a new fact and is reported.
        self.world.reopen_pull()
        self.world.close_pull()
        out, _ = self.fails("comment", "could not all be removed", **late)
        self.assertEqual(
            (out["state"], self.meta(self.world.comments[0])), ("cleanup-failed", ("none", "cleanup-failed"))
        )
        self.ok("finalize-comment", **done, **env)
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "removed"))

    def test_finalize_comment_command(self):
        env = {"PR_NUMBER": "12", "PREVIEW_COMMENT_MARKER": MARKER}
        self.ready()
        self.world.pulls[12]["state"] = "closed"
        self.ok("finalize-comment", CLEANUP_ACTION="closed", CLEANUP_RESULT="failure", **env)
        self.assertEqual(self.meta(self.world.comments[0])[1], "cleanup-failed")
        self.ok("finalize-comment", CLEANUP_ACTION="closed", CLEANUP_RESULT="success", CLEANUP_OUTCOME="removed", **env)
        self.assertEqual(self.meta(self.world.comments[0]), ("none", "removed"))
        self.world.pulls[12]["state"] = "open"
        self.ok("finalize-comment", CLEANUP_ACTION="reopened", CLEANUP_RESULT="skipped", **env)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))
        self.fails("finalize-comment", "closed or reopened", CLEANUP_ACTION="deleted", **env)
        before = self.world.comments[0]["body"]
        self.ok(
            "finalize-comment", CLEANUP_ACTION="closed", CLEANUP_RESULT="success", CLEANUP_OUTCOME="reopened", **env
        )
        self.assertEqual(self.world.comments[0]["body"], before)

    def test_a_delayed_reopen_job_keeps_a_newer_ready_comment(self):
        env = {"PR_NUMBER": "12", "PREVIEW_COMMENT_MARKER": MARKER, "CLEANUP_ACTION": "reopened"}
        self.world.close_pull()
        mark = self.world.reopen_pull() - 1
        self.ok("comment", **self.comment_env(CLOSE_MARK=str(mark)))
        self.ok("finalize-comment", **env)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
        self.assertIn("pages.dev", self.world.comments[0]["body"])

    def test_a_reopen_withdraws_a_ready_comment_from_before_the_close_even_for_the_same_commit(self):
        env = {"PR_NUMBER": "12", "PREVIEW_COMMENT_MARKER": MARKER, "CLEANUP_ACTION": "reopened"}
        self.ok("comment", **self.comment_env())
        # The pull request closed and reopened before any cleanup started, so no cleanup result exists.
        self.world.close_pull()
        self.world.reopen_pull()
        self.ok("finalize-comment", **env)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_a_reopen_withdraws_a_comment_for_an_older_head(self):
        client, cfg = GitHub("t", self.url), self.cfg()
        for old in ("ready", "failed", "build-failed", "unavailable", "pending"):
            with self.subTest(old):
                self.world.comments.clear()
                self.world.pulls[12]["head"]["sha"] = SHA
                self.ready()
                if old != "ready":
                    self.update(old, SHA)
                self.assertEqual(self.meta(self.world.comments[0]), (SHA, old))
                self.world.pulls[12]["head"]["sha"] = NEW_SHA
                self.assertEqual(comment.reopen_comment(client, REPO, 12, cfg, ""), ("updated", "pending"))
                self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "pending"))
        self.assertEqual(comment.reopen_comment(client, REPO, 12, cfg, ""), ("unchanged", "none"))
        self.world.comments.clear()
        self.assertEqual(comment.reopen_comment(client, REPO, 12, cfg, ""), ("unchanged", "none"))

    def test_a_ready_run_that_started_before_a_close_never_advertises_its_possibly_deleted_preview(self):
        env = {"PR_NUMBER": "12", "PREVIEW_COMMENT_MARKER": MARKER}
        self.ok("comment", **self.comment_env())
        self.world.close_pull()
        self.ok("finalize-comment", CLEANUP_ACTION="closed", CLEANUP_RESULT="success", CLEANUP_OUTCOME="removed", **env)
        mark = self.world.reopen_pull() - 1
        self.ok("finalize-comment", CLEANUP_ACTION="reopened", **env)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))
        # A publisher resolved before the close finishes only now: its deployment is the deleted one.
        out = self.ok("comment", **self.comment_env(CLOSE_MARK="0"))
        self.assertEqual((out["state"], out["comment-sha"]), ("pending", SHA))
        self.assertNotIn("preview-url", out)
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])
        # The build the reopen triggered resolved after the close, so it may advertise its own preview.
        out = self.ok("comment", **self.comment_env(CLOSE_MARK=str(mark), PREVIEW_URL=f"https://5678abcd.{SUBDOMAIN}"))
        self.assertEqual((out["state"], out["preview-url"]), ("ready", f"https://5678abcd.{SUBDOMAIN}"))
        self.assertEqual(comment.parse_close_mark(self.world.comments[0]["body"]), str(mark))
        # And the older run, arriving last, cannot replace it again.
        out = self.ok("comment", **self.comment_env(CLOSE_MARK="0"))
        self.assertEqual(out["state"], "ready")
        self.assertNotIn("preview-url", out)
        self.assertIn("5678abcd", self.world.comments[0]["body"])

    def test_an_older_failure_never_replaces_a_ready_comment_from_after_a_reopen(self):
        self.ok("comment", **self.comment_env())
        self.world.close_pull()
        mark = self.world.reopen_pull() - 1
        newer = f"https://5678abcd.{SUBDOMAIN}"
        self.ok("comment", **self.comment_env(CLOSE_MARK=str(mark), PREVIEW_URL=newer))
        older = {"CLOSE_MARK": "0", "STAGE_RESULT": "success", "DEPLOY_RESULT": "success"}
        for label, extra in {
            "verify failed": {"VERIFY_RESULT": "failure"},
            "build failed": {"RESOLVE_RESULT": "build-failed"},
            "artifact missing": {"RESOLVE_RESULT": "unavailable"},
            "not built": {"RESOLVE_RESULT": "not-built"},
        }.items():
            with self.subTest(label):
                env = self.comment_env(**{**older, **extra})
                if label in ("verify failed", "artifact missing"):
                    out, _ = self.fails("comment", "not published", **env)
                else:
                    out = self.ok("comment", **env)
                self.assertEqual((out["state"], out["comment-sha"]), ("ready", SHA))
                self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
                self.assertIn("5678abcd", self.world.comments[0]["body"])

    def test_a_failure_resolved_before_a_close_is_not_written_after_the_reopen(self):
        self.ready()
        self.world.close_pull()
        self.world.reopen_pull()
        self.fails("comment", "not published", **self.comment_env(VERIFY_RESULT="failure", CLOSE_MARK="0"))
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))

    def test_not_built_withdraws_a_stale_preview_without_creating_a_comment(self):
        gone = {"RESOLVE_RESULT": "not-built", "STAGE_RESULT": "skipped", "DEPLOY_RESULT": "skipped", "VERIFY_RESULT": "skipped", "PREVIEW_URL": ""}  # fmt: skip
        out = self.ok("comment", **self.comment_env(**gone))
        self.assertEqual((out["state"], self.world.comments), ("none", []))
        self.ready()
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        out = self.ok("comment", **self.comment_env(HEAD_SHA=NEW_SHA, **gone))
        self.assertEqual((out["state"], out["comment-sha"]), ("not-built", NEW_SHA))
        self.assertNotIn("preview-url", out)
        self.assertEqual(self.meta(self.world.comments[0]), (NEW_SHA, "not-built"))
        self.assertIn("Commit: `" + NEW_SHA + "`", self.world.comments[0]["body"])
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_not_built_keeps_a_verified_preview_of_the_same_commit_but_not_an_older_one(self):
        gone = {"RESOLVE_RESULT": "not-built", "STAGE_RESULT": "skipped", "DEPLOY_RESULT": "skipped", "VERIFY_RESULT": "skipped", "PREVIEW_URL": ""}  # fmt: skip
        self.ready()
        out = self.ok("comment", **self.comment_env(**gone))
        self.assertEqual(out["state"], "ready")
        self.assertNotIn("preview-url", out)
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
        self.world.close_pull()
        mark = self.world.reopen_pull() - 1
        self.ok("comment", **self.comment_env(CLOSE_MARK=str(mark), **gone))
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "not-built"))

    def test_a_close_during_the_ready_write_is_caught_by_the_recheck(self):
        def close_and_reopen():
            self.world.after_comment_write = None
            self.world.close_pull()
            self.world.reopen_pull()

        self.ok("comment", **self.comment_env(RESOLVE_RESULT="build-failed"))
        self.world.after_comment_write = close_and_reopen
        out = self.ok("comment", **self.comment_env())
        self.assertEqual((out["state"], out["comment-sha"]), ("pending", SHA))
        self.assertNotIn("preview-url", out)
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_a_run_that_deleted_the_previews_of_a_pull_request_that_reopened_withdraws_the_stale_comment(self):
        self.ok("comment", **self.comment_env())
        self.world.close_pull()
        self.world.reopen_pull()
        out = self.ok("comment", **self.comment_env(DEPLOY_OUTCOME="closed", PREVIEW_URL="", VERIFY_RESULT="skipped"))
        self.assertEqual((out["state"], out["comment-sha"]), ("pending", SHA))
        self.assertNotIn("pages.dev", self.world.comments[0]["body"])

    def test_the_close_mark_is_the_newest_closed_event(self):
        client = GitHub("t", self.url)
        self.assertEqual(comment.current_close_mark(client, REPO, 12), "0")
        self.world.add_event("labeled")
        self.world.add_event("reopened")
        self.assertEqual(comment.current_close_mark(client, REPO, 12), "0")
        first = self.world.close_pull()
        self.assertEqual(comment.current_close_mark(client, REPO, 12), str(first))
        self.world.reopen_pull()
        for _ in range(250):
            self.world.add_event("labeled")
        self.assertEqual(comment.current_close_mark(client, REPO, 12), str(first))
        second = self.world.close_pull()
        self.assertEqual(comment.current_close_mark(client, REPO, 12), str(second))

    def test_a_cleanup_that_finishes_after_a_reopen_withdraws_the_deleted_preview(self):
        env = {"PR_NUMBER": "12", "PREVIEW_COMMENT_MARKER": MARKER, "CLEANUP_ACTION": "closed"}
        self.ok("comment", **self.comment_env())
        gone = f"https://1234abcd.{SUBDOMAIN} https://pr-12.{SUBDOMAIN}"
        self.ok(
            "finalize-comment", CLEANUP_RESULT="success", CLEANUP_OUTCOME="removed", CLEANUP_REMOVED_URLS=gone, **env
        )
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "pending"))
        self.ok("comment", **self.comment_env(PREVIEW_URL=f"https://5678abcd.{SUBDOMAIN}"))
        self.ok(
            "finalize-comment", CLEANUP_RESULT="success", CLEANUP_OUTCOME="removed", CLEANUP_REMOVED_URLS=gone, **env
        )
        self.assertEqual(self.meta(self.world.comments[0]), (SHA, "ready"))
        self.assertIn("5678abcd", self.world.comments[0]["body"])


class LifecycleTests(Base):
    """The deploy and cleanup gates as the workflows run them, in order."""

    def setUp(self):
        super().setUp()
        self.stage = self.dir / "stage"
        self.source = {
            "RUN_ID": "555",
            "RUN_ATTEMPT": "1",
            "ARTIFACT_ID": "900",
            "ARTIFACT_DIGEST": self.world.artifacts[0]["digest"],
            "ARTIFACT_SIZE": str(self.world.artifacts[0]["size_in_bytes"]),
            "HEAD_SHA": SHA,
            "PR_NUMBER": "12",
            "STAGE_DIR": str(self.stage),
        }
        self.ok("stage", **self.source)

    def test_preflight_proceeds_for_an_open_current_pull_request(self):
        out = self.ok("preflight", **self.source)
        self.assertEqual((out["proceed"], out["subdomain"], out["file-count"]), ("true", SUBDOMAIN, "2"))

    def test_preflight_refuses_a_tampered_stage_or_wrong_identity(self):
        (self.stage / "site" / "index.html").write_text("tampered")
        self.fails("preflight", "differs from its manifest", **self.source)
        (self.stage / "site" / "index.html").write_bytes(GOOD_SITE["index.html"])
        self.fails("preflight", "not the one this run resolved", **dict(self.source, HEAD_SHA=NEW_SHA))

    def test_preflight_refuses_an_unusable_project_or_missing_credentials(self):
        self.world.cf_project["source"] = {"type": "github"}
        self.fails("preflight", "Git-connected", **self.source)
        self.world.cf_project["source"] = None
        self.fails("preflight", "CLOUDFLARE_API_TOKEN is empty", CLOUDFLARE_API_TOKEN="", **self.source)
        self.assertEqual(self.world.deployments, [])

    def test_preflight_skips_when_the_head_moved_and_removes_previews_when_closed(self):
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        out = self.ok("preflight", **self.source)
        self.assertEqual((out["proceed"], out["outcome"]), ("false", "superseded"))
        self.world.add_deployment(7, "pr-12", SHA)
        self.world.pulls[12]["state"] = "closed"
        out = self.ok("preflight", **self.source)
        self.assertEqual((out["proceed"], out["outcome"]), ("false", "closed"))
        self.assertEqual(self.world.deployments, [])

    def test_a_failed_removal_on_the_closed_paths_is_reported_as_cleanup_failed(self):
        self.world.add_deployment(7, "pr-12", SHA)
        self.world.fail_delete.add(uid(7))
        self.world.pulls[12]["state"] = "closed"
        out = self.ok("preflight", **self.source)
        self.assertEqual((out["proceed"], out["outcome"]), ("false", "cleanup-failed"))
        out = self.ok("confirm", PREFLIGHT_PROCEED="true", **self.source)
        self.assertEqual(out["outcome"], "cleanup-failed")
        self.assertEqual(len(self.world.deployments), 1)

    def test_confirm_reports_the_deployment_and_settles_races(self):
        deployment = self.world.add_deployment(9, "pr-12", SHA, hash8="1234abcd")
        proceed = dict(self.source, PREFLIGHT_PROCEED="true")
        out = self.ok("confirm", DEPLOYMENT_URL_HINT=f"https://1234abcd.{SUBDOMAIN}", **proceed)
        self.assertEqual(
            (out["outcome"], out["deployment-id"], out["deployment-url"]),
            ("deployed", deployment["id"], deployment["url"]),
        )
        out = self.ok("confirm", DEPLOYMENT_URL_HINT="https://evil.example.com", **proceed)
        self.assertEqual(out["outcome"], "deployed")
        self.world.pulls[12]["head"]["sha"] = NEW_SHA
        out = self.ok("confirm", **proceed)
        self.assertEqual(out["outcome"], "superseded")
        self.assertNotIn("deployment-url", out)
        self.assertEqual(len(self.world.deployments), 1)
        self.world.pulls[12]["head"]["sha"] = SHA
        self.world.pulls[12]["state"] = "closed"
        out = self.ok("confirm", **proceed)
        self.assertEqual(out["outcome"], "closed")
        self.assertEqual(self.world.deployments, [])

    def test_confirm_does_nothing_unless_the_preflight_allowed_the_deployment(self):
        self.world.add_deployment(9, "pr-12", SHA)
        self.assertEqual(self.ok("confirm", PREFLIGHT_PROCEED="false", **self.source), {})
        self.fails("confirm", "must be true or false", **self.source)
        self.assertEqual(len(self.world.deployments), 1)

    def test_confirm_fails_when_no_matching_deployment_exists(self):
        self.world.add_deployment(9, "pr-12", NEW_SHA)
        self.fails("confirm", "not listed by Cloudflare", PREFLIGHT_PROCEED="true", **self.source)

    def cleanup_env(self, **extra):
        return dict({"PR_NUMBER": "12"}, **extra)

    def test_cleanup_removes_previews_of_a_closed_pull_request_and_keeps_other_pull_requests(self):
        self.world.add_deployment(1, "pr-12", SHA, aliases=[f"https://pr-12.{SUBDOMAIN}"])
        self.world.add_deployment(2, "pr-12", NEW_SHA)
        self.world.add_deployment(3, "pr-13", SHA)
        self.world.add_deployment(4, "main", SHA, env="production")
        self.world.pulls[12]["state"] = "closed"
        out = self.ok("cleanup", **self.cleanup_env())
        self.assertEqual(out["outcome"], "removed")
        self.assertEqual({d["id"] for d in self.world.deployments}, {uid(3), uid(4)})
        self.assertEqual(
            sorted(out["removed-urls"].split()),
            sorted([f"https://00000001.{SUBDOMAIN}", f"https://00000002.{SUBDOMAIN}", f"https://pr-12.{SUBDOMAIN}"]),
        )
        again = self.ok("cleanup", **self.cleanup_env())
        self.assertEqual((again["outcome"], again.get("removed-urls", "")), ("removed", ""))

    def test_cleanup_keeps_the_preview_of_a_reopened_pull_request(self):
        self.world.add_deployment(1, "pr-12", SHA)
        out = self.ok("cleanup", **self.cleanup_env())
        self.assertEqual(out["outcome"], "reopened")
        self.assertEqual(len(self.world.deployments), 1)

    def test_cleanup_fails_loudly_when_a_deployment_cannot_be_removed(self):
        self.world.add_deployment(1, "pr-12", SHA)
        self.world.add_deployment(2, "pr-12", SHA)
        self.world.fail_delete.add(uid(1))
        self.world.pulls[12]["state"] = "closed"
        out, _ = self.fails("cleanup", "1 deletion(s) failed", **self.cleanup_env())
        self.assertEqual(out["outcome"], "failed")
        self.assertEqual({d["id"] for d in self.world.deployments}, {uid(1)})

    def test_an_unverified_cleanup_still_reports_what_it_deleted_and_fails(self):
        self.world.add_deployment(1, "pr-12", SHA)
        self.world.fail_list_after_delete = True
        self.world.pulls[12]["state"] = "closed"
        out, _ = self.fails("cleanup", "unverified", **self.cleanup_env())
        self.assertEqual((out["outcome"], out["removed-urls"]), ("failed", f"https://00000001.{SUBDOMAIN}"))
        self.assertEqual(self.world.deployments, [])

    def test_cleanup_refuses_to_delete_from_a_project_that_is_not_the_pinned_direct_upload_project(self):
        self.world.add_deployment(1, "pr-12", SHA)
        self.world.pulls[12]["state"] = "closed"
        self.world.cf_project["source"] = {"type": "github"}
        self.fails("cleanup", "Git-connected", **self.cleanup_env())
        self.assertEqual(len(self.world.deployments), 1)


class VerifyTests(Base):
    def spec(self, **page):
        page.setdefault("path", "/")
        return verify.load_spec(json.dumps({"pages": [page], "retries": 3, "retry_delay": 1}), SHA, "12")

    def html(self, body, ctype="text/html; charset=utf-8"):
        return 200, {"Content-Type": ctype}, body.encode()

    def check(self, spec):
        verify.verify(self.url, spec)

    def test_spec_validation(self):
        bad = [
            "not json",
            "[]",
            json.dumps({"pages": []}),
            json.dumps({"pages": [{"path": "https://evil.example/"}]}),
            json.dumps({"pages": [{"path": "/", "bogus": 1}]}),
            json.dumps({"pages": [{"path": "/", "matches": [{"pattern": "("}]}]}),
            json.dumps({"pages": [{"path": "/", "matches": [{"pattern": "a", "min": 3, "max": 1}]}]}),
            json.dumps({"pages": [{"path": "/", "contains": [""]}]}),
            json.dumps({"pages": [{"path": "/", "status": 99}]}),
            json.dumps({"pages": [{"path": "/"}], "retries": 1000}),
            json.dumps({"pages": [{"path": "/"}], "unknown": 1}),
        ]
        for text in bad:
            with self.subTest(text), self.assertRaises(util.PreviewError):
                verify.load_spec(text, SHA, "12")

    def test_passes_when_content_commit_matches_links_and_assets_are_present(self):
        self.world.site["/"] = self.html(
            f'<html><link rel="stylesheet" href="assets/app.css"><script src="/js/app.js"></script>'
            f'<a href="/AUTHENTICATION/">auth</a><img src="data:image/png;base64,AAA">'
            f"<p>build {SHA}</p><tr><td>a</td></tr><tr><td>b</td></tr></html>"
        )
        self.world.site["/assets/app.css"] = (200, {}, b"body{}")
        self.world.site["/js/app.js"] = (200, {}, b"1")
        self.world.site["/AUTHENTICATION/"] = (200, {}, b"x")
        self.check(
            self.spec(
                contains=["{sha}"],
                not_contains=["Traceback"],
                matches=[{"pattern": "<tr>", "min": 2, "max": 2}],
                links=["/AUTHENTICATION/"],
                check_assets=True,
                content_type="text/html",
            )
        )

    def test_checks_image_srcset_candidates(self):
        self.world.site["/"] = self.html('<img src="/a.png" srcset="/a.png 1x, /a@2x.png 2x">')
        self.world.site["/a.png"] = (200, {}, b"1")
        with self.assertRaises(util.PreviewError), contextlib.redirect_stdout(io.StringIO()) as out:
            self.check(self.spec(check_assets=True))
        self.assertIn("a@2x.png answered 404", out.getvalue())
        self.world.site["/a@2x.png"] = (200, {}, b"2")
        self.check(self.spec(check_assets=True))

    def test_srcset_candidates_follow_the_html_splitting_rules(self):
        cases = {
            "/a.png 1x, /b.png 2x": ["/a.png", "/b.png"],
            "data:image/png;base64,AAAA 1x, /retina.png 2x": ["data:image/png;base64,AAAA", "/retina.png"],
            "/a.png,/b.png": ["/a.png,/b.png"],
            "/a.png, /b.png 100w, ": ["/a.png", "/b.png"],
            "/a.png 1x,,/b.png": ["/a.png", "/b.png"],
            "": [],
        }
        for value, expected in cases.items():
            with self.subTest(value):
                self.assertEqual(verify.parse_srcset(value), expected)
        self.world.site["/"] = self.html('<img srcset="data:image/png;base64,AAAA 1x, /retina.png 2x">')
        self.world.site["/retina.png"] = (200, {}, b"1")
        self.check(self.spec(check_assets=True))
        self.assertNotIn("/AAAA", [request[1] for request in self.world.requests])

    def test_an_empty_first_base_href_still_wins_over_a_later_one(self):
        self.world.site["/docs/"] = self.html('<base href=""><base href="/ignored/"><link href="app.css">')
        self.world.site["/docs/app.css"] = (200, {}, b"body{}")
        self.check(self.spec(path="/docs/", check_assets=True))
        del self.world.site["/docs/app.css"]
        self.world.site["/ignored/app.css"] = (200, {}, b"body{}")
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/docs/", check_assets=True))

    def test_placeholders_are_substituted_inside_json_containers(self):
        self.world.site["/data.json"] = self.html(
            json.dumps({"build": {"sha": SHA, "labels": [f"pr-12-{SHA[:7]}"], SHA: 12}}), "application/json"
        )
        equals = {"sha": "{sha}", "labels": ["pr-{pr}-{short_sha}"], "{sha}": 12}
        self.check(self.spec(path="/data.json", json=[{"path": "build", "equals": equals}]))
        equals["labels"] = ["pr-{pr}-other"]
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/data.json", json=[{"path": "build", "equals": equals}]))

    def test_a_data_or_javascript_base_falls_back_to_the_document_url(self):
        self.world.site["/missing/"] = self.html('<base href="data:text/plain,ignored"><img src="/missing.png">')
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/missing/", check_assets=True))
        self.world.site["/missing/"] = self.html('<base href="JavaScript:void(0)"><img src="/missing.png">')
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/missing/", check_assets=True))
        self.world.site["/missing.png"] = (200, {}, b"x")
        self.check(self.spec(path="/missing/", check_assets=True))

    def test_json_paths_take_the_same_placeholders(self):
        self.world.site["/data.json"] = self.html(json.dumps({"builds": {"12": {"sha": SHA}}}), "application/json")
        self.check(self.spec(path="/data.json", json=[{"path": "builds.{pr}.sha", "equals": "{sha}"}]))
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/data.json", json=[{"path": "builds.13.sha", "equals": "{sha}"}]))

    def test_relative_references_follow_the_base_element(self):
        self.world.site["/docs/"] = self.html(
            '<base href="/site/"><base href="/ignored/"><link rel="stylesheet" href="app.css"><a href="page/">p</a>'
        )
        self.world.site["/site/app.css"] = (200, {}, b"body{}")
        self.world.site["/site/page/"] = (200, {}, b"x")
        self.check(self.spec(path="/docs/", check_assets=True, links=["/site/page/"]))
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/docs/", links=["/docs/page/"]))
        del self.world.site["/site/app.css"]
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/docs/", check_assets=True))

    def test_reports_failed_expectations(self):
        self.world.site["/"] = self.html('<link href="/missing.css"><p>old</p><a href="/other/">x</a>')
        failing = {
            "contains": ["{sha}"],
            "not_contains": ["old"],
            "matches": [{"pattern": "<tr>", "min": 1}],
            "links": ["/AUTHENTICATION/"],
            "check_assets": True,
            "content_type": "application/json",
            "status": 404,
        }
        for key, value in failing.items():
            with self.subTest(key), self.assertRaises(util.PreviewError):
                self.check(self.spec(**{key: value}))

    def test_status_expectations_and_json_checks(self):
        self.world.site["/gone/"] = (404, {}, b"nope")
        self.check(self.spec(path="/gone/", status=404))
        self.world.site["/data.json"] = self.html(
            json.dumps({"a": {"b": [10, {"c": "{sha}"}]}}).replace("{sha}", SHA), "application/json"
        )
        self.check(self.spec(path="/data.json", json=[{"path": "a.b.1.c", "equals": "{sha}"}, {"path": "a.b.0"}]))
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/data.json", json=[{"path": "a.b.0", "equals": 11}]))
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/data.json", json=[{"path": "a.z"}]))

    def test_retries_until_the_preview_propagates(self):
        calls = []

        def eventually(world):
            calls.append(1)
            return self.html("ready") if len(calls) >= 3 else (404, {}, b"")

        self.world.site["/"] = eventually
        self.check(self.spec(contains=["ready"]))
        self.assertEqual(self.sleeps, [1, 1])
        calls.clear()
        self.world.site["/"] = (404, {}, b"")
        with self.assertRaises(util.PreviewError):
            self.check(self.spec())

    def test_follows_only_same_origin_redirects(self):
        self.world.site["/old"] = (301, {"Location": "/new"}, b"")
        self.world.site["/new"] = self.html("moved")
        self.check(self.spec(path="/old", contains=["moved"]))
        elsewhere = self.url.replace("127.0.0.1", "localhost") + "/elsewhere"
        self.world.site["/elsewhere"] = self.html("reachable if followed")
        self.world.site["/away"] = (302, {"Location": elsewhere}, b"")
        with self.assertRaises(util.PreviewError), contextlib.redirect_stdout(io.StringIO()) as out:
            self.check(self.spec(path="/away"))
        self.assertIn("redirects away from the preview origin", out.getvalue())
        self.assertFalse([1 for _, path, _ in self.world.requests if path == "/elsewhere"])
        self.world.site["/loop"] = (302, {"Location": "/loop"}, b"")
        with self.assertRaises(util.PreviewError):
            self.check(self.spec(path="/loop"))

    def test_only_immutable_pages_dev_origins_are_checked(self):
        spec = self.spec()
        for origin in (
            "https://example.com",
            f"https://{PROJECT}.pages.dev",
            "https://abcd.pages.dev.evil.com",
            "http://localhost:1",
        ):
            with self.subTest(origin), self.assertRaises(util.PreviewError):
                verify.verify(origin, spec)

    def test_verify_command_uses_the_commit_and_sends_no_credentials(self):
        self.world.site["/"] = self.html(f"build {SHA[:7]}")
        spec = json.dumps({"pages": [{"path": "/", "contains": ["{short_sha}", "build"]}]})
        self.ok("verify", PREVIEW_URL=self.url, VERIFY_SPEC=spec, HEAD_SHA=SHA, PR_NUMBER="12")
        self.assertTrue(all("Authorization" not in headers for _, path, headers in self.world.requests if path == "/"))
        missing = json.dumps({"pages": [{"path": "/", "contains": ["zzz"]}], "retries": 1})
        self.fails("verify", "failed", PREVIEW_URL=self.url, VERIFY_SPEC=missing, HEAD_SHA=SHA, PR_NUMBER="12")


if __name__ == "__main__":
    unittest.main(verbosity=1)
