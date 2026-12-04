#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.9"
# dependencies = ["pyyaml==6.0.3"]
# ///
"""Keep the gitleaks history to one code scanning upload per commit.

Every workflow that uploads the `gitleaks/history` category is a code scanning
configuration of its own. When the Lint caller and the Secret scan caller both
upload it on push, each commit gets two uploads of the same history, and a
failed upload shows up twice in the tool status banner. The Secret scan caller
owns the upload (after each merge, weekly and on dispatch); the Lint caller
sets `upload-gitleaks-history: false` and only scans. This test fails when:

- lint.yml has no optional boolean `upload-gitleaks-history` input defaulting
  to true, or a job uploading `gitleaks/history` doesn't pass it to gitleaks.sh;
- a workflow other than lint.yml uploads `gitleaks/history` itself;
- this repository's callers of lint.yml and lint-include.yml don't leave
  exactly one job uploading `gitleaks/history`, in secret-scan-caller.yml;
- a caller sets one of the inputs that decide this to an expression.

Broken copies are checked too, to prove the test bites.
"""

from __future__ import annotations

import copy
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"
LINT = ".github/workflows/lint.yml"
INCLUDE = ".github/workflows/lint-include.yml"
OWNER = ".github/workflows/secret-scan-caller.yml"
CATEGORY = "gitleaks/history"
INPUT = "upload-gitleaks-history"
ENV = "UPLOAD_GITLEAKS_HISTORY"
# Events that scan only a pull request's own commits (scripts/lint/gitleaks.sh):
# every other event scans and uploads the full history.
PR_EVENTS = {"pull_request", "pull_request_target", "merge_group"}
# The inputs that decide whether a caller job uploads the history.
DECIDING = ("lint-gitleaks", "upload-sarif", INPUT)


def triggers(workflow: dict) -> dict:
    # PyYAML (YAML 1.1) reads the `on` key as True.
    on = workflow.get("on", workflow.get(True)) or {}
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list):
        return {event: None for event in on}
    return on


def call_inputs(workflow: dict) -> dict:
    return (triggers(workflow).get("workflow_call") or {}).get("inputs") or {}


def called(uses: str) -> str | None:
    """lint.yml or lint-include.yml when a job calls one of them, local or pinned."""
    path = (uses or "").split("@", 1)[0]
    for target in (LINT, INCLUDE):
        if path.endswith("/" + target) or path == target:
            return target
    return None


def history_uploads(workflow: dict) -> list[tuple[str, dict, dict]]:
    """(job id, job, upload step) for each step uploading the gitleaks history."""
    found = []
    for job_id, job in (workflow.get("jobs") or {}).items():
        for step in (job or {}).get("steps") or []:
            if ((step or {}).get("with") or {}).get("category") == CATEGORY:
                found.append((job_id, job, step))
    return found


def check_lint(lint: dict) -> list[str]:
    problems: list[str] = []
    spec = call_inputs(lint).get(INPUT) or {}
    if spec.get("type") != "boolean" or spec.get("required") is not False or spec.get("default") is not True:
        problems.append(f"lint.yml input {INPUT} must be an optional boolean with default: true")
    uploads = history_uploads(lint)
    if not uploads:
        problems.append(f"lint.yml has no step uploading {CATEGORY}")
    for job_id, job, _ in uploads:
        scan = (
            next(
                (s for s in job.get("steps") or [] if (s or {}).get("id") == "gitleaks"),
                None,
            )
            or {}
        )
        if (scan.get("env") or {}).get(ENV) != f"${{{{ inputs.{INPUT} }}}}":
            problems.append(f"lint.yml jobs.{job_id}: the gitleaks step must set {ENV}: ${{{{ inputs.{INPUT} }}}}")
    return problems


def check_callers(workflows: dict[str, dict]) -> list[str]:
    problems: list[str] = []
    defaults = {
        target: {name: (spec or {}).get("default") for name, spec in call_inputs(workflows[target]).items()}
        for target in (LINT, INCLUDE)
    }
    uploaders = []
    for path, workflow in sorted(workflows.items()):
        if path != LINT and history_uploads(workflow):
            problems.append(f"{path} uploads {CATEGORY} itself; only lint.yml may, for its callers")
        if "workflow_call" in triggers(workflow):
            continue  # a reusable workflow, not a caller setup
        if not set(triggers(workflow)) - PR_EVENTS:
            continue  # pull requests scan only their own commits
        for job_id, job in (workflow.get("jobs") or {}).items():
            target = called((job or {}).get("uses"))
            if not target:
                continue
            given = job.get("with") or {}
            values = {}
            for name in DECIDING:
                value = given.get(name, defaults[target].get(name))
                if not isinstance(value, bool):
                    problems.append(f"{path} jobs.{job_id}.with.{name} must be true or false, got {value!r}")
                values[name] = value is True
            if all(values.values()):
                uploaders.append(f"{path} jobs.{job_id}")
    if len(uploaders) == 1 and uploaders[0].startswith(OWNER + " "):
        return problems
    problems.append(
        f"exactly one caller job must upload {CATEGORY}, in {OWNER} (the others set {INPUT}: false); "
        f"got {uploaders or 'none'}"
    )
    return problems


def check(workflows: dict[str, dict]) -> list[str]:
    return check_lint(workflows[LINT]) + check_callers(workflows)


def broken_copies(workflows: dict[str, dict]):
    """Yield (description, workflows) pairs that check() must reject."""

    def mutate(description, path, change):
        broken = copy.deepcopy(workflows)
        change(broken[path])
        return description, broken

    def caller_job(workflow):
        return next(job for job in workflow["jobs"].values() if called(job.get("uses")) == LINT)

    def gitleaks_step(workflow):
        return next(s for s in workflow["jobs"]["gitleaks"]["steps"] if s.get("id") == "gitleaks")

    yield mutate(
        "the Lint caller uploading the history too",
        ".github/workflows/lint-caller.yml",
        lambda w: caller_job(w)["with"].pop(INPUT, None),
    )
    yield mutate(
        "no caller uploading the history",
        OWNER,
        lambda w: w["jobs"]["gitleaks"]["with"].update({INPUT: False}),
    )
    yield mutate(
        "an expression deciding the upload",
        ".github/workflows/lint-caller.yml",
        lambda w: caller_job(w)["with"].update({INPUT: "${{ github.event_name == 'schedule' }}"}),
    )
    yield mutate(
        "a caller uploading the history itself",
        OWNER,
        lambda w: w["jobs"]["gitleaks"].update({"steps": [{"with": {"category": CATEGORY}}]}),
    )
    yield mutate(
        "the input not reaching gitleaks.sh",
        LINT,
        lambda w: gitleaks_step(w)["env"].pop(ENV, None),
    )
    yield mutate(
        "the history upload off by default",
        LINT,
        lambda w: call_inputs(w).setdefault(INPUT, {}).update({"default": False}),
    )


def main() -> int:
    workflows = {
        f".github/workflows/{path.name}": yaml.safe_load(path.read_text(encoding="utf-8"))
        for path in sorted(WORKFLOWS.glob("*.y*ml"))
    }
    failures = check(workflows)
    cases = list(broken_copies(workflows))
    for description, broken in cases:
        if not check(broken):
            failures.append(f"self-test: {description} was not caught")

    if failures:
        print(f"✖ {len(failures)} gitleaks history upload problem(s):", file=sys.stderr)
        for failure in failures:
            print(f"  - {failure}", file=sys.stderr)
        return 1
    print(f"✓ only {OWNER} uploads {CATEGORY}; {len(cases)} broken variants are caught.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
