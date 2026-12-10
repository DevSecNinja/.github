"""Bounded download, validation and staging of the untrusted site artifact.

The artifact is static data that a pull request built. It is downloaded by id
through the API, checked against the digest GitHub recorded for it, and
unpacked by this code only: no entry may leave the target directory, link, be
special, collide with another entry, exceed the limits, or configure how
Cloudflare serves the site. The result is a tree plus a manifest that the
deploy job checks again before it uploads anything.
"""

from __future__ import annotations

import json
import os
import re
import stat
import unicodedata
import zipfile
import zlib
from dataclasses import dataclass
from typing import Any

from .util import (
    DIGEST_RE,
    HttpError,
    PreviewError,
    check_url,
    env,
    env_int,
    request,
    safe,
    sha256_file,
)

MANIFEST_VERSION = 1
MAX_MANIFEST_BYTES = 16 * 1024 * 1024
# Cloudflare Pages rejects files over 25 MiB.
CLOUDFLARE_MAX_FILE_BYTES = 26214400

# Names that configure routing, headers, Functions, Workers or credentials. They
# are rejected anywhere in the tree, case-insensitively.
CONFIG_NAMES = {
    "_worker.js",
    "_routes.json",
    "_headers",
    "_redirects",
    "wrangler.toml",
    "wrangler.json",
    "wrangler.jsonc",
    ".assetsignore",
    ".git",
    "node_modules",
}
CONFIG_PATTERNS = (re.compile(r"^\.env(?:\..*)?$"), re.compile(r"^\.dev\.vars(?:\..*)?$"))
# Under a top-level functions/ directory these are Functions routes.
FUNCTION_SUFFIXES = (".js", ".mjs", ".cjs", ".ts", ".mts", ".cts", ".jsx", ".tsx", ".wasm")


@dataclass
class Limits:
    max_files: int
    max_file_bytes: int
    max_total_bytes: int
    required_files: list[str]

    @classmethod
    def from_env(cls) -> Limits:
        required = [line.strip() for line in env("REQUIRED_FILES").splitlines() if line.strip()]
        return cls(
            max_files=env_int("MAX_FILES", 20000, 1, 100000),
            max_file_bytes=env_int("MAX_FILE_BYTES", CLOUDFLARE_MAX_FILE_BYTES, 1, CLOUDFLARE_MAX_FILE_BYTES),
            max_total_bytes=env_int("MAX_TOTAL_BYTES", 524288000, 1, 4 * 1024**3),
            required_files=required,
        )


def split_name(name: str) -> list[str]:
    """The components of an archive path, or an error for anything but a plain relative path."""
    if not name or len(name.encode("utf-8", "surrogatepass")) > 1024:
        raise PreviewError(f"unusable path {safe(name)}")
    if "\\" in name or name.startswith("/") or re.match(r"^[A-Za-z]:", name):
        raise PreviewError(f"absolute or backslash path {safe(name)}")
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in name):
        raise PreviewError(f"control character in path {safe(name)}")
    parts = name[:-1].split("/") if name.endswith("/") else name.split("/")
    for part in parts:
        if part in ("", ".", ".."):
            raise PreviewError(f"path traversal or empty component in {safe(name)}")
        if len(part) > 255:
            raise PreviewError(f"component too long in {safe(name)}")
    return parts


def policy_violation(parts: list[str]) -> str | None:
    lowered = [part.lower() for part in parts]
    for part in lowered:
        if part in CONFIG_NAMES or any(pattern.match(part) for pattern in CONFIG_PATTERNS):
            return f"deployment configuration {safe(part)}"
    if lowered[0] == "functions" and len(lowered) > 1 and lowered[-1].endswith(FUNCTION_SUFFIXES):
        return "Cloudflare Functions code under functions/"
    return None


def collision_key(parts: list[str]) -> str:
    return "/".join(unicodedata.normalize("NFC", part).casefold() for part in parts)


def check_mode(info: zipfile.ZipInfo, is_dir: bool) -> None:
    if info.flag_bits & 0x1:
        raise PreviewError(f"encrypted entry {safe(info.filename)}")
    if info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
        raise PreviewError(f"unsupported compression for {safe(info.filename)}")
    mode = info.external_attr >> 16
    kind = stat.S_IFMT(mode)
    if kind == 0:
        return
    if kind != (stat.S_IFDIR if is_dir else stat.S_IFREG):
        raise PreviewError(f"link or special file {safe(info.filename)}")


def plan_entries(infos: list[zipfile.ZipInfo], limits: Limits) -> list[tuple[zipfile.ZipInfo, list[str], bool]]:
    if len(infos) > 2 * limits.max_files + 1000:
        raise PreviewError("the archive has too many entries")
    seen: dict[str, str] = {}
    prefixes = set()
    files = []
    plan = []
    violations: list[str] = []
    declared = 0
    for info in infos:
        # orig_filename is the name as stored; zipfile rewrites os.sep in filename on Windows.
        raw_name = info.orig_filename
        is_dir = raw_name.endswith("/")
        parts = split_name(raw_name)
        check_mode(info, is_dir)
        key = collision_key(parts)
        if key in seen:
            raise PreviewError(f"duplicate or case-colliding path {safe(raw_name)}")
        seen[key] = raw_name
        for index in range(1, len(parts)):
            prefixes.add(collision_key(parts[:index]))
        reason = policy_violation(parts)
        if reason:
            violations.append(f"{safe(raw_name)}: {reason}")
        if not is_dir:
            if info.file_size > limits.max_file_bytes:
                raise PreviewError(f"{safe(raw_name)} is larger than {limits.max_file_bytes} bytes")
            declared += info.file_size
            if declared > limits.max_total_bytes:
                raise PreviewError(f"the archive holds more than {limits.max_total_bytes} bytes")
            files.append(key)
        plan.append((info, parts, is_dir))
    if violations:
        shown = "; ".join(violations[:10])
        raise PreviewError(f"the site contains files that must not be deployed: {shown}")
    if len(files) > limits.max_files:
        raise PreviewError(f"the site has more than {limits.max_files} files")
    if not files:
        raise PreviewError("the site has no files")
    for key in files:
        if key in prefixes:
            raise PreviewError(f"{safe(seen[key])} is both a file and a directory")
    return plan


def extract(zip_path: str, out_dir: str, limits: Limits) -> list[dict[str, Any]]:
    """Unpack the archive into the empty directory out_dir and return its manifest entries."""
    if os.path.exists(out_dir) and os.listdir(out_dir):
        raise PreviewError("the staging directory is not empty")
    os.makedirs(out_dir, exist_ok=True)
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_BINARY", 0)
    try:
        with zipfile.ZipFile(zip_path) as archive:
            plan = plan_entries(archive.infolist(), limits)
            total = 0
            for info, parts, is_dir in plan:
                target = os.path.join(out_dir, *parts)
                if is_dir:
                    os.makedirs(target, exist_ok=True)
                    continue
                os.makedirs(os.path.dirname(target), exist_ok=True)
                written = 0
                with archive.open(info) as source, os.fdopen(os.open(target, flags, 0o644), "wb") as sink:
                    while True:
                        chunk = source.read(65536)
                        if not chunk:
                            break
                        written += len(chunk)
                        total += len(chunk)
                        if written > info.file_size or total > limits.max_total_bytes:
                            raise PreviewError(f"{safe(info.filename)} is larger than its header says")
                        sink.write(chunk)
                if written != info.file_size:
                    raise PreviewError(f"{safe(info.filename)} is shorter than its header says")
    except (zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error, EOFError, RuntimeError, NotImplementedError) as exc:
        raise PreviewError(f"the artifact is not a valid archive: {type(exc).__name__}") from exc
    return walk_tree(out_dir, limits)


def walk_tree(root: str, limits: Limits) -> list[dict[str, Any]]:
    """Every file under root with its size and digest; links, special files and policy hits are errors."""
    entries: list[dict[str, Any]] = []
    total = 0
    pending = [(root, [])]
    while pending:
        directory, parts = pending.pop()
        with os.scandir(directory) as scan:
            children = sorted(scan, key=lambda item: item.name)
        for child in children:
            child_parts = parts + [child.name]
            info = os.lstat(child.path)
            reason = policy_violation(child_parts)
            if reason:
                raise PreviewError(f"{safe('/'.join(child_parts))}: {reason}")
            if stat.S_ISDIR(info.st_mode):
                pending.append((child.path, child_parts))
            elif stat.S_ISREG(info.st_mode) and info.st_nlink == 1:
                if info.st_size > limits.max_file_bytes:
                    raise PreviewError(f"{safe('/'.join(child_parts))} is larger than {limits.max_file_bytes} bytes")
                total += info.st_size
                if total > limits.max_total_bytes or len(entries) >= limits.max_files:
                    raise PreviewError("the staged site exceeds the file or size limits")
                entries.append({"path": "/".join(child_parts), "size": info.st_size, "sha256": sha256_file(child.path)})
            else:
                raise PreviewError(f"link or special file {safe('/'.join(child_parts))}")
    entries.sort(key=lambda item: item["path"])
    present = {entry["path"] for entry in entries}
    for required in limits.required_files:
        split_name(required)
        if required not in present:
            raise PreviewError(f"the required file {safe(required)} is missing from the site")
    if not entries:
        raise PreviewError("the site has no files")
    return entries


def write_manifest(stage_dir: str, entries: list[dict[str, Any]], source: dict[str, Any]) -> None:
    manifest = {
        "version": MANIFEST_VERSION,
        "source": source,
        "file_count": len(entries),
        "total_bytes": sum(entry["size"] for entry in entries),
        "files": entries,
    }
    rendered = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode("utf-8") + b"\n"
    # The deploy job refuses a larger manifest, so refuse it here rather than stage a site that cannot deploy.
    if len(rendered) > MAX_MANIFEST_BYTES:
        raise PreviewError(
            f"the site's file listing is larger than {MAX_MANIFEST_BYTES} bytes; use fewer or shorter paths"
        )
    with open(os.path.join(stage_dir, "manifest.json"), "wb") as handle:
        handle.write(rendered)


def check_stage(stage_dir: str, limits: Limits, source: dict[str, Any]) -> dict[str, Any]:
    """Check a staged tree against its manifest and the expected identity (deploy job)."""
    if sorted(os.listdir(stage_dir)) != ["manifest.json", "site"]:
        raise PreviewError("the staged artifact must hold exactly site/ and manifest.json")
    manifest_path = os.path.join(stage_dir, "manifest.json")
    info = os.lstat(manifest_path)
    if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_MANIFEST_BYTES:
        raise PreviewError("the staged manifest is not a regular file of a sane size")
    try:
        with open(manifest_path, encoding="utf-8") as handle:
            manifest = json.load(handle)
    except (OSError, ValueError) as exc:
        raise PreviewError("the staged manifest is unreadable") from exc
    if manifest.get("version") != MANIFEST_VERSION or manifest.get("source") != source:
        raise PreviewError("the staged artifact is not the one this run resolved")
    site = os.path.join(stage_dir, "site")
    if os.path.islink(site) or not os.path.isdir(site):
        raise PreviewError("the staged site is not a directory")
    entries = walk_tree(site, limits)
    if entries != manifest.get("files"):
        raise PreviewError("the staged site differs from its manifest")
    return manifest


def download_artifact(
    api_base: str, token: str, repo: str, artifact_id: int, dest: str, expected_digest: str, max_bytes: int
) -> None:
    """Fetch the artifact zip by id and verify its sha256 digest.

    GitHub answers with a redirect to signed storage; that second request
    carries no credentials.
    """
    if not DIGEST_RE.fullmatch(expected_digest):
        raise PreviewError("the expected artifact digest is malformed")
    url = f"{api_base.rstrip('/')}/repos/{repo}/actions/artifacts/{artifact_id}/zip"
    headers = {"Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json"}
    first = request("GET", url, headers=headers)
    if first.status not in (301, 302, 303, 307, 308):
        raise HttpError(first.status, url, first.body[:500])
    location = first.headers.get("location", "")
    check_url(location)
    second = request("GET", location, sink=dest, max_bytes=max_bytes, timeout=300)
    if second.status != 200:
        raise HttpError(second.status, location)
    if f"sha256:{second.sha256}" != expected_digest:
        raise PreviewError("the downloaded artifact does not match the digest GitHub recorded")
