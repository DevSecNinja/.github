#!/usr/bin/env python3
"""Fail on commit-SHA action pins that Renovate can't track.

A step of .github/workflows/lint.yml (next to actionlint), run the same way in
both lint modes. It checks every `uses:` line in the tracked workflows
(.github/workflows/), composite actions (action.yml) and workflow templates
(workflow-templates/).

Renovate's github-actions manager reads the version of a SHA pin from the
comment after it: `uses: owner/repo@<40-hex SHA> # v1.2.3`. Without such a
comment (`# reviewed`, or no comment at all) it reports the dependency as an
`unversioned-reference` and never updates it. This check follows Renovate's
own comment parser (lib/modules/manager/github-actions/parse.ts): the comment
passes when it starts with a version (`v1`, `v1.2.3`, `1.2.3`, `tag=v1.2.3`,
`name-v1.2.3`) or is a single token, which Renovate tracks as a branch or
tag name (`# main`).

zizmor's ref-version-mismatch audit reports the same pins, but only in code
scanning; this check blocks them.

Env: ACTION_PINS_ROOT (default: the working directory).
"""

from __future__ import annotations

import os
import re
import subprocess
import sys

USES_LINE = re.compile(r"^(?P<prefix>\s+(?:-\s+)?uses\s*:\s*)(?P<remainder>.+)$")
REPOSITORY_REF = re.compile(r"^(?:https://[^/]+/)?[^/]+/[^/]+(?:/.+?)?@(?P<ref>.+)$")
LONG_SHA = re.compile(r"^[0-9a-fA-F]{40}$")
# Renovate's pinTokenRe and bareTokenRe.
VERSION_COMMENT = re.compile(
    r"^\s*(?:(?:renovate\s*:\s*)?(?:pin\s+|tag\s*=\s*)?|ratchet:[\w-]+/[.\w-]+(?:/[.\w-]+)*)?@?"
    r"(?:[\w-]*[-/])?v?\d+(?:\.\d+(?:\.\d+)?)?(?:-[a-zA-Z0-9.]+)?"
)
BARE_TOKEN = re.compile(r"^\s*\S+\s*$")
TRACKED_FILES = re.compile(
    r"(?:^|/)\.github/workflows/[^/]+\.ya?ml$|(?:^|/)action\.ya?ml$|^workflow-templates/[^/]+\.ya?ml$"
)
MAX_ANNOTATIONS = 50


def escape_data(value: str) -> str:
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def escape_property(value: str) -> str:
    return escape_data(value).replace(":", "%3A").replace(",", "%2C")


def unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        return value[1:-1]
    return value


def untracked_pin(line: str) -> str | None:
    """Return the action reference when the line pins a SHA Renovate can't track."""
    match = USES_LINE.match(line)
    if not match:
        return None
    remainder = match.group("remainder").rstrip("\r\n")
    if remainder.startswith("#"):
        return None
    # YAML starts a comment at a `#` after a space or a tab, but Renovate
    # finds it only after a space: a tab-separated comment is part of its ref.
    comment = re.search(r"[ \t]#", remainder)
    value = unquote(remainder if comment is None else remainder[: comment.start()])
    if value.startswith(("./", "../", "$/", "docker://")):
        return None
    reference = REPOSITORY_REF.match(value)
    if not reference or not LONG_SHA.match(reference.group("ref")):
        return None
    if comment is not None and remainder[comment.start()] == " ":
        body = remainder[comment.end() :]
        if body.strip() != "ratchet:exclude" and (VERSION_COMMENT.match(body) or BARE_TOKEN.match(body)):
            return None
    return value


def tracked_files(root: str) -> list[str]:
    listing = subprocess.run(  # noqa: S603 (fixed git arguments, no shell)
        ["git", "-C", root, "ls-files", "-z"],  # noqa: S607 (git from PATH, like the other lint scripts)
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    return sorted(path for path in listing.split("\0") if path and TRACKED_FILES.search(path))


def main() -> int:
    root = os.environ.get("ACTION_PINS_ROOT") or "."
    try:
        files = tracked_files(root)
    except (OSError, subprocess.CalledProcessError) as error:
        stderr = getattr(error, "stderr", "") or ""
        print(
            f"::error title=Action pin check::Can't list the tracked files: {escape_data(stderr.strip() or str(error))}"
        )
        return 2
    findings: list[tuple[str, int, str]] = []
    unreadable = 0
    for path in files:
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
                for number, line in enumerate(handle, start=1):
                    value = untracked_pin(line)
                    if value:
                        findings.append((path, number, value))
        except OSError as error:
            unreadable += 1
            print(
                f"::error file={escape_property(path)},title=Action pin check::"
                + escape_data(f"Can't read {path}: {error}")
            )

    if not findings:
        if unreadable:
            return 2
        print(f"✓ Every commit-SHA action pin has a version comment Renovate can track ({len(files)} files checked).")
        return 0

    for path, number, value in findings[:MAX_ANNOTATIONS]:
        print(
            f"::error file={escape_property(path)},line={number},title=Untracked action pin::"
            + escape_data(
                f"{value} is pinned to a commit SHA without a version comment, so Renovate never updates it. "
                "Pin the SHA of a released tag and put its tag after it: `@<sha> # v1.2.3`."
            )
        )
    if len(findings) > MAX_ANNOTATIONS:
        print(f"… and {len(findings) - MAX_ANNOTATIONS} more.")
    print(
        f"::error title=Untracked action pins::{len(findings)} `uses:` line(s) pin a commit SHA without a version "
        "comment. Renovate reads the version from that comment (`uses: owner/repo@<sha> # v1.2.3`) and skips a pin "
        "without one. A pin that follows a branch names it instead (`# main`). See "
        "https://github.com/DevSecNinja/.github/blob/main/docs/architecture.md#lint-lintyml"
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
