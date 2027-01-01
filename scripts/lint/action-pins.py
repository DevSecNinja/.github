#!/usr/bin/env python3
"""Fail on commit-SHA action pins that Renovate can't track.

A step of .github/workflows/lint.yml (next to actionlint), run the same way in
both lint modes. It checks every action reference (a job's or a step's
`uses:`) in the tracked workflows (.github/workflows/), composite actions
(action.yml) and workflow templates (workflow-templates/). The files are
parsed as YAML, so `uses:` text in a `run:` script, or a `uses` key under
`with:` or `env:`, is not an action reference.

Renovate's github-actions manager reads the version of a SHA pin from the
comment after it: `uses: owner/repo@<40-hex SHA> # v1.2.3`. Without such a
comment (`# reviewed`, or no comment at all) it reports the dependency as an
`unversioned-reference` and never updates it. This check follows Renovate's
own line parser (lib/modules/manager/github-actions/parse.ts): the comment
follows the value after a space and passes when it starts with a version
(`v1`, `v1.2.3`, `1.2.3`, `tag=v1.2.3`, `name-v1.2.3`) or is a single token,
which Renovate tracks as a branch or tag name (`# main`). Renovate reads only
the one-line block form, so a SHA pin in a flow mapping, under a quoted key or
with its value on the next line fails too.

zizmor's ref-version-mismatch audit reports the same pins, but only in code
scanning; this check blocks them.

Runs with the runner's system Python, which ships PyYAML.
Env: ACTION_PINS_ROOT (default: the working directory).
"""

from __future__ import annotations

import os
import re
import subprocess
import sys

import yaml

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
UNTRACKED = (
    "{value} is pinned to a commit SHA without a version comment, so Renovate never updates it. "
    "Pin the SHA of a released tag and put its tag after it: `@<sha> # v1.2.3`."
)
UNREADABLE_LAYOUT = (
    "{value} is pinned to a commit SHA in a layout Renovate doesn't read (a flow mapping, a quoted key or a value "
    "on the next line), so it never updates it. Write it on one line: `uses: owner/repo@<sha> # v1.2.3`."
)


def escape_data(value: str) -> str:
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def escape_property(value: str) -> str:
    return escape_data(value).replace(":", "%3A").replace(",", "%2C")


def is_sha_pin(value: str) -> bool:
    if value.startswith(("./", "../", "$/", "docker://")):
        return False
    reference = REPOSITORY_REF.match(value)
    return bool(reference and LONG_SHA.match(reference.group("ref")))


def tracked_comment(line: str, value: str) -> bool | None:
    """Whether Renovate reads a version from the one-line `uses:` on this line.

    None when Renovate doesn't read the line as `uses: <value>` at all.
    """
    match = USES_LINE.match(line.rstrip("\r\n"))
    if not match or match.group("remainder").startswith("#"):
        return None
    remainder = match.group("remainder")
    # YAML starts a comment at a `#` after a space or a tab, but Renovate
    # finds it only after a space: a tab-separated comment is part of its ref.
    comment = re.search(r"[ \t]#", remainder)
    written = (remainder if comment is None else remainder[: comment.start()]).strip()
    if len(written) >= 2 and written[0] == written[-1] and written[0] in "'\"":
        written = written[1:-1]
    if written != value:
        return None
    if comment is None or remainder[comment.start()] != " ":
        return False
    body = remainder[comment.end() :]
    return body.strip() != "ratchet:exclude" and bool(VERSION_COMMENT.match(body) or BARE_TOKEN.match(body))


def mapping_get(node: yaml.Node, key: str) -> yaml.Node | None:
    if isinstance(node, yaml.MappingNode):
        for key_node, value in node.value:
            if isinstance(key_node, yaml.ScalarNode) and key_node.value == key:
                return value
    return None


def step_uses(steps: yaml.Node | None):
    if isinstance(steps, yaml.SequenceNode):
        for step in steps.value:
            uses = mapping_get(step, "uses")
            if isinstance(uses, yaml.ScalarNode):
                yield uses


def uses_values(document: yaml.Node):
    """Yield the value node of every action reference in a workflow or action.

    Only `jobs.<id>.uses`, `jobs.<id>.steps[*].uses` and (composite actions)
    `runs.steps[*].uses`: a `uses` key under `with:` or `env:` is data.
    """
    jobs = mapping_get(document, "jobs")
    if isinstance(jobs, yaml.MappingNode):
        for _, job in jobs.value:
            uses = mapping_get(job, "uses")
            if isinstance(uses, yaml.ScalarNode):
                yield uses
            yield from step_uses(mapping_get(job, "steps"))
    yield from step_uses(mapping_get(mapping_get(document, "runs"), "steps"))


def findings_in(text: str) -> list[tuple[int, str, str]]:
    lines = text.splitlines()
    found = []
    # PyYAML rejects a tab before a comment that GitHub accepts. Parse a copy
    # with spaces there (lines and columns stay put) and check the comments
    # in the original.
    parsed = re.sub(r"[ \t]+(?=#)", lambda blank: " " * len(blank.group()), text)
    for document in yaml.compose_all(parsed, Loader=yaml.SafeLoader):
        if document is None:
            continue
        for node in uses_values(document):
            if not is_sha_pin(node.value):
                continue
            number = node.start_mark.line
            tracked = tracked_comment(lines[number], node.value) if number < len(lines) else None
            if tracked is None:
                found.append((number + 1, node.value, UNREADABLE_LAYOUT))
            elif not tracked:
                found.append((number + 1, node.value, UNTRACKED))
    return sorted(found)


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
    findings: list[tuple[str, int, str, str]] = []
    unreadable = 0
    for path in files:
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
                text = handle.read()
            findings.extend((path, number, value, message) for number, value, message in findings_in(text))
        except (OSError, yaml.YAMLError) as error:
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

    for path, number, value, message in findings[:MAX_ANNOTATIONS]:
        print(
            f"::error file={escape_property(path)},line={number},title=Untracked action pin::"
            + escape_data(message.format(value=value))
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
