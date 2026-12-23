#!/usr/bin/env python3
"""Pin down which jobs of the reusable workflows run for representative events.

Every job that runs is billed at least one full minute, so the job-level `if:`
conditions in pages.yml and lint.yml are part of the cost contract (ADR 0010).
This script reads those conditions straight from the workflow files, evaluates
them with a small evaluator for the subset of the GitHub Actions expression
language they use, propagates `needs:` the way Actions does (an unmet need
skips a job unless its condition calls a status function), and compares the
resulting set of running jobs with the expectations below. It also runs the
lint starter template (`workflow-templates/lint.yml`) through the same
evaluator for public, private, internal and unknown visibility.

Standard library only, so it runs anywhere `python3` exists.
"""

from __future__ import annotations

import math
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"


# --------------------------------------------------------------------------
# Workflow parsing (just job ids, `needs:`, job-level `if:` and
# `continue-on-error:`).
# --------------------------------------------------------------------------


def folded_scalar(lines: list[str], i: int, value: str) -> tuple[str, int]:
    """The value of the key on line `i` with YAML line folding applied, and the next line to read."""
    # Block scalars (`>-`) and wrapped plain scalars both continue on
    # deeper-indented lines; YAML folds either into one line.
    parts = [] if value in (">-", ">", "|-", "|") else [value]
    j = i + 1
    while j < len(lines) and lines[j].startswith("      ") and lines[j].strip():
        parts.append(lines[j].strip())
        j += 1
    return " ".join(parts), j


def parse_jobs(path: Path) -> dict[str, dict]:
    return parse_job_lines(path.read_text(encoding="utf-8").splitlines())


def input_defaults(text: str) -> dict[str, object]:
    """The `default:` of every `workflow_call` input of a reusable workflow, by input name."""
    defaults: dict[str, object] = {}
    in_inputs = False
    name = None
    for line in text.splitlines():
        if re.match(r"^    inputs:\s*$", line):
            in_inputs = True
            continue
        if in_inputs and line.strip() and not line.lstrip().startswith("#") and not line.startswith("      "):
            break
        if not in_inputs:
            continue
        match = re.match(r"^      ([A-Za-z0-9_-]+):\s*$", line)
        if match:
            name = match.group(1)
            continue
        # Descriptions wrap on deeper lines, so `default:` at this indent is the input's own.
        match = re.match(r"^        default:\s*(.*?)\s*$", line)
        if match and name:
            value = match.group(1).strip("\"'")
            defaults[name] = {"true": True, "false": False}.get(value, value)
    return defaults


def parse_job_lines(lines: list[str]) -> dict[str, dict]:
    jobs: dict[str, dict] = {}
    in_jobs = False
    current = None
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.rstrip() == "jobs:":
            in_jobs = True
            i += 1
            continue
        if in_jobs and re.match(r"^\S", line):
            in_jobs = False
        if not in_jobs:
            i += 1
            continue
        match = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
        if match:
            current = match.group(1)
            jobs[current] = {"if": None, "needs": [], "continue-on-error": None}
            i += 1
            continue
        if current is None:
            i += 1
            continue
        match = re.match(r"^    (if|continue-on-error):\s*(.*)$", line)
        if match:
            jobs[current][match.group(1)], i = folded_scalar(lines, i, match.group(2).strip())
            continue
        match = re.match(r"^    needs:\s*(.*)$", line)
        if match:
            value = match.group(1).strip()
            if value.startswith("["):
                jobs[current]["needs"] = [v.strip() for v in value.strip("[]").split(",") if v.strip()]
            elif value:
                jobs[current]["needs"] = [value]
            else:
                j = i + 1
                while j < len(lines) and re.match(r"^      - ", lines[j]):
                    jobs[current]["needs"].append(lines[j].strip()[2:].strip())
                    j += 1
                i = j
                continue
        i += 1
    return jobs


# --------------------------------------------------------------------------
# Expression evaluator (GitHub Actions semantics for the subset in use).
# --------------------------------------------------------------------------

TOKEN = re.compile(
    r"""\s*(?:
        (?P<str>'(?:[^']|'')*')
      | (?P<num>\d+(?:\.\d+)?)
      | (?P<op>==|!=|&&|\|\||!|\(|\)|,)
      | (?P<ident>[A-Za-z_][A-Za-z0-9_.\-]*)
    )""",
    re.VERBOSE,
)
STATUS_FUNCTIONS = re.compile(r"\b(success|always|cancelled|failure)\(")


def tokenize(text: str) -> list[tuple[str, str]]:
    tokens = []
    pos = 0
    text = text.strip()
    while pos < len(text):
        match = TOKEN.match(text, pos)
        if not match or match.end() == pos:
            raise ValueError(f"cannot tokenize at {text[pos : pos + 30]!r}")
        kind = match.lastgroup
        tokens.append((kind, match.group(kind)))
        pos = match.end()
        while pos < len(text) and text[pos].isspace():
            pos += 1
    return tokens


def kind_of(value) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "bool"
    if isinstance(value, (int, float)):
        return "number"
    if isinstance(value, str):
        return "string"
    return "object"


def to_number(value) -> float:
    kind = kind_of(value)
    if kind == "null":
        return 0.0
    if kind == "bool":
        return 1.0 if value else 0.0
    if kind == "number":
        return float(value)
    if kind == "string":
        stripped = value.strip()
        if not stripped:
            return 0.0
        try:
            return float(stripped)
        except ValueError:
            return math.nan
    return math.nan


def loose_equal(left, right) -> bool:
    left_kind, right_kind = kind_of(left), kind_of(right)
    if left_kind == right_kind:
        if left_kind == "string":
            return left.lower() == right.lower()
        if left_kind == "object":
            return left is right
        return left == right
    return to_number(left) == to_number(right)


def truthy(value) -> bool:
    if value is None or value is False or value == "":
        return False
    if kind_of(value) == "number":
        return not (value == 0 or math.isnan(value))
    return True


class Evaluator:
    def __init__(self, context: dict, needs_ok: bool):
        self.context = context
        self.needs_ok = needs_ok

    def evaluate(self, expression: str):
        expression = expression.strip()
        if expression.startswith("${{") and expression.endswith("}}"):
            expression = expression[3:-2]
        self.tokens = tokenize(expression)
        self.pos = 0
        value = self.parse_or()
        if self.pos != len(self.tokens):
            raise ValueError(f"unexpected token {self.tokens[self.pos]} in {expression!r}")
        return value

    def peek(self):
        return self.tokens[self.pos] if self.pos < len(self.tokens) else (None, None)

    def take(self, op=None):
        token = self.peek()
        if op is not None and token[1] != op:
            raise ValueError(f"expected {op!r}, got {token}")
        self.pos += 1
        return token

    def parse_or(self):
        left = self.parse_and()
        while self.peek()[1] == "||":
            self.take()
            right = self.parse_and()
            left = left if truthy(left) else right
        return left

    def parse_and(self):
        left = self.parse_comparison()
        while self.peek()[1] == "&&":
            self.take()
            right = self.parse_comparison()
            left = right if truthy(left) else left
        return left

    def parse_comparison(self):
        left = self.parse_unary()
        while self.peek()[1] in ("==", "!="):
            op = self.take()[1]
            right = self.parse_unary()
            equal = loose_equal(left, right)
            left = equal if op == "==" else not equal
        return left

    def parse_unary(self):
        if self.peek()[1] == "!":
            self.take()
            return not truthy(self.parse_unary())
        return self.parse_primary()

    def parse_primary(self):
        kind, text = self.take()
        if text == "(":
            value = self.parse_or()
            self.take(")")
            return value
        if kind == "str":
            return text[1:-1].replace("''", "'")
        if kind == "num":
            return float(text)
        if kind != "ident":
            raise ValueError(f"unexpected token {text!r}")
        if text in ("true", "false"):
            return text == "true"
        if text == "null":
            return None
        if self.peek()[1] == "(":
            self.take()
            args = []
            while self.peek()[1] != ")":
                args.append(self.parse_or())
                if self.peek()[1] == ",":
                    self.take()
            self.take(")")
            return self.call(text, args)
        value = self.context
        for part in text.split("."):
            value = value.get(part) if isinstance(value, dict) else None
        return value

    def call(self, name, args):
        if name == "success":
            return self.needs_ok
        if name == "always":
            return True
        if name in ("cancelled", "failure"):
            return False
        if name == "format":
            result = str(args[0])
            for index, arg in enumerate(args[1:]):
                result = result.replace("{" + str(index) + "}", "" if arg is None else str(arg))
            return result
        raise ValueError(f"unsupported function {name}()")


def running_jobs(jobs: dict[str, dict], context: dict, outputs: dict | None = None) -> set[str]:
    """Simulate the run, assuming every job that starts succeeds."""
    results: dict[str, str] = {}
    outputs = outputs or {}
    pending = list(jobs)
    while pending:
        progressed = False
        for job in list(pending):
            needs = jobs[job]["needs"]
            if any(need not in results for need in needs):
                continue
            needs_ok = all(results[need] == "success" for need in needs)
            ctx = dict(context)
            ctx["needs"] = {
                need: {"result": results[need], "outputs": outputs.get(need, {}) if results[need] == "success" else {}}
                for need in needs
            }
            condition = jobs[job]["if"]
            if condition is None:
                runs = needs_ok
            else:
                value = truthy(Evaluator(ctx, needs_ok).evaluate(condition))
                runs = value if STATUS_FUNCTIONS.search(condition) else needs_ok and value
            results[job] = "success" if runs else "skipped"
            pending.remove(job)
            progressed = True
        if not progressed:
            raise ValueError(f"unresolvable needs among {pending}")
    return {job for job, result in results.items() if result == "success"}


# --------------------------------------------------------------------------
# Scenarios.
# --------------------------------------------------------------------------

failures: list[str] = []


def check(workflow: str, name: str, actual: set[str], expected: set[str]) -> None:
    if actual != expected:
        failures.append(f"{workflow}: {name}\n    expected: {sorted(expected)}\n    actual:   {sorted(actual)}")


def pages_context(
    event_name,
    *,
    action=None,
    actor="DevSecNinja",
    author=None,
    ref="refs/heads/main",
    changes=None,
    fork=False,
    preview=True,
):
    event: dict = {"repository": {"name": "site", "private": True}}
    if event_name == "pull_request":
        event.update(
            action=action,
            pull_request={
                "user": {"login": author or actor},
                "head": {"repo": {"full_name": "someone/site" if fork else "DevSecNinja/site"}, "sha": "abc"},
            },
        )
        if changes is not None:
            event["changes"] = changes
    return {
        "github": {
            "event_name": event_name,
            "event": event,
            "actor": actor,
            "ref": ref,
            "repository": "DevSecNinja/site",
        },
        "inputs": {
            "cloudflare-preview": preview,
            "github-pages": True,
            "production-branch": "main",
            "cloudflare-custom-domain": "",
        },
    }


PAGES_OUTPUTS = {
    "validate-inputs": {"enabled": "true", "targets": "[]", "deploy-production": "false", "project-name": "site"}
}
PRODUCTION = {"validate-inputs", "test", "deploy"}
PREVIEW = {"validate-inputs", "test", "deploy-preview"}
TEST_ONLY = {"validate-inputs", "test"}
CLOSE = {"validate-inputs", "close-preview"}
NOTHING: set[str] = set()

pages = parse_jobs(WORKFLOWS / "pages.yml")
pages_scenarios = [
    ("push to main", pages_context("push"), PRODUCTION),
    ("push to main by renovate[bot] (branch automerge)", pages_context("push", actor="renovate[bot]"), PRODUCTION),
    ("workflow_dispatch on main", pages_context("workflow_dispatch"), PRODUCTION),
    ("human PR opened", pages_context("pull_request", action="opened"), PREVIEW),
    ("human PR synchronize", pages_context("pull_request", action="synchronize"), PREVIEW),
    (
        "human PR, previews disabled",
        pages_context("pull_request", action="opened", preview=False),
        {"validate-inputs", "test"},
    ),
    (
        "fork PR opened",
        pages_context("pull_request", action="opened", fork=True),
        {"validate-inputs", "test"},
    ),
    ("Renovate PR synchronize", pages_context("pull_request", action="synchronize", actor="renovate[bot]"), TEST_ONLY),
    (
        "Renovate PR updated by a human",
        pages_context("pull_request", action="synchronize", author="renovate[bot]"),
        TEST_ONLY,
    ),
    ("Dependabot PR opened", pages_context("pull_request", action="opened", actor="dependabot[bot]"), TEST_ONLY),
    (
        "Renovate edits its PR body",
        pages_context("pull_request", action="edited", actor="renovate[bot]", changes={"body": {"from": "old"}}),
        NOTHING,
    ),
    ("human edits PR title", pages_context("pull_request", action="edited", changes={"title": {"from": "x"}}), NOTHING),
    (
        "human changes PR base branch",
        pages_context("pull_request", action="edited", changes={"base": {"ref": {"from": "develop"}}}),
        PREVIEW,
    ),
    ("human PR closed", pages_context("pull_request", action="closed"), CLOSE),
    ("human PR closed, previews disabled", pages_context("pull_request", action="closed", preview=False), NOTHING),
    ("fork PR closed", pages_context("pull_request", action="closed", fork=True), NOTHING),
    ("Renovate PR automerged", pages_context("pull_request", action="closed", actor="renovate[bot]"), NOTHING),
    ("Renovate PR merged by a human", pages_context("pull_request", action="closed", author="renovate[bot]"), NOTHING),
]
for name, context, expected in pages_scenarios:
    check("pages.yml", name, running_jobs(pages, context, PAGES_OUTPUTS), expected)


def step_if(path: Path, job: str, step: str) -> str:
    """The `if:` of step `step` in job `job`, with YAML line folding applied."""
    lines = path.read_text(encoding="utf-8").splitlines()
    start = lines.index(f"  {job}:")
    for i in range(start + 1, len(lines)):
        if re.match(r"^  \S", lines[i]):
            break
        if lines[i] == f"      - name: {step}":
            for j in range(i + 1, len(lines)):
                if lines[j].startswith("      - ") or re.match(r"^  \S", lines[j]):
                    break
                match = re.match(r"^        if:\s*(.*)$", lines[j])
                if match:
                    value = match.group(1).strip()
                    parts = [] if value in (">-", ">", "|-", "|") else [value]
                    k = j + 1
                    while k < len(lines) and lines[k].startswith("          ") and lines[k].strip():
                        parts.append(lines[k].strip())
                        k += 1
                    return " ".join(parts)
    raise ValueError(f"no `if:` on step {step!r} of job {job!r} in {path}")


# Cloudflare detection is a step of validate-inputs (DevSecNinja/.github#737):
# its outputs gate every Cloudflare job, and it must not run where no
# Cloudflare secret or preview can exist (bot and fork PRs), so a failure there
# can't skip the tests. The job scenarios above can't see a step condition.
detect_if = step_if(WORKFLOWS / "pages.yml", "validate-inputs", "Detect Cloudflare secrets")
detect_scenarios = {
    "push to main": True,
    "push to main by renovate[bot] (branch automerge)": True,
    "workflow_dispatch on main": True,
    "human PR opened": True,
    "human PR synchronize": True,
    "human changes PR base branch": True,
    "human PR closed": True,
    "fork PR opened": False,
    "Renovate PR synchronize": False,
    "Renovate PR updated by a human": False,
    "Dependabot PR opened": False,
}
pages_contexts = {name: context for name, context, _ in pages_scenarios}
for name, want in detect_scenarios.items():
    got = truthy(Evaluator(pages_contexts[name], True).evaluate(detect_if))
    if got != want:
        failures.append(f"pages.yml: {name}\n    Cloudflare detection step runs: expected {want}, actual {got}")


lint_text = (WORKFLOWS / "lint.yml").read_text(encoding="utf-8")
# Inputs a caller doesn't pass take the reusable workflow's own defaults, so
# the scenarios simulate every job a caller gets, not a hand-picked list.
LINT_DEFAULTS = input_defaults(lint_text)
for required in ("lint-line-endings", "lint-attestations", "lint-fail-on-error", "lint-job-mode", "upload-sarif"):
    if required not in LINT_DEFAULTS:
        failures.append(f"lint.yml: no default parsed for the `{required}` input")


def lint_context(
    *, mode="auto", private=False, has_repository=True, event_name="pull_request", defaults=None, **toggles
):
    inputs = dict(LINT_DEFAULTS if defaults is None else defaults)
    inputs["lint-job-mode"] = mode
    inputs.update({f"lint-{k.replace('_', '-')}": v for k, v in toggles.items()})
    event = {"repository": {"private": private}} if has_repository else {"schedule": "0 0 * * 1"}
    return {"github": {"event_name": event_name, "event": event}, "inputs": inputs}


lint = parse_jobs(WORKFLOWS / "lint.yml")
PER_LINTER = {
    "dprint",
    "yamlfmt",
    "yamllint",
    "actionlint",
    "gitleaks",
    "go",
    "shellcheck",
    "shfmt",
    "checkov",
    "trivy",
    "zizmor",
    "ruff",
    "biome",
    "psscriptanalyzer",
    "inline-scripts",
    "line-endings",
    "attestations",
}
SINGLE = {"all-linters"}
lint_scenarios = [
    ("public repo, auto", lint_context(), PER_LINTER),
    ("private repo, auto", lint_context(private=True), SINGLE),
    (
        "schedule event without repository payload, auto",
        lint_context(has_repository=False, event_name="schedule"),
        PER_LINTER,
    ),
    ("public repo, single", lint_context(mode="single"), SINGLE),
    ("private repo, parallel", lint_context(mode="parallel", private=True), PER_LINTER),
    (
        "private repo, parallel, go and trivy off",
        lint_context(mode="parallel", private=True, go=False, trivy=False),
        PER_LINTER - {"go", "trivy"},
    ),
    ("public repo, config drift on", lint_context(config_drift=True), PER_LINTER | {"config-drift"}),
    ("public repo, inline scripts off", lint_context(inline_scripts=False), PER_LINTER - {"inline-scripts"}),
    ("private repo, zizmor blocking", lint_context(private=True, zizmor_blocking=True), SINGLE),
    ("public repo, zizmor blocking", lint_context(zizmor_blocking=True), PER_LINTER | {"zizmor-gate"}),
    (
        "private repo, parallel, zizmor blocking",
        lint_context(mode="parallel", private=True, zizmor_blocking=True),
        PER_LINTER | {"zizmor-gate"},
    ),
    ("public repo, single, zizmor blocking", lint_context(mode="single", zizmor_blocking=True), SINGLE),
    (
        "private repo, zizmor blocking but zizmor off",
        lint_context(private=True, zizmor=False, zizmor_blocking=True),
        SINGLE,
    ),
    ("invalid mode fails loudly in the single job", lint_context(mode="bogus"), SINGLE),
]
for name, context, expected in lint_scenarios:
    check("lint.yml", name, running_jobs(lint, context), expected)


def labeler_context(event_name, *, author="DevSecNinja", fork=False):
    event: dict = {}
    if event_name == "issues":
        event["issue"] = {"user": {"login": author}}
    else:
        event["pull_request"] = {
            "user": {"login": author},
            "head": {"repo": {"full_name": "someone/repo" if fork else "DevSecNinja/repo"}},
        }
    return {"github": {"event_name": event_name, "event": event, "repository": "DevSecNinja/repo"}}


labeler = parse_jobs(WORKFLOWS / "labeler.yml")
labeler_scenarios = [
    ("human opens or edits an issue", labeler_context("issues"), {"issue-labeler"}),
    ("Renovate edits its Dependency Dashboard", labeler_context("issues", author="renovate[bot]"), NOTHING),
    ("same-repository PR", labeler_context("pull_request"), {"pr-labeler"}),
    ("fork PR", labeler_context("pull_request", fork=True), NOTHING),
]
for name, context, expected in labeler_scenarios:
    check("labeler.yml", name, running_jobs(labeler, context), expected)

# links.yml: one job per event, so a PR never gets the scheduled job's issues: write.
links = parse_jobs(WORKFLOWS / "links.yml")
links_scenarios = [
    ("pull request", {"github": {"event_name": "pull_request"}}, {"pull-request"}),
    ("weekly schedule", {"github": {"event_name": "schedule"}}, {"scheduled"}),
    ("workflow_dispatch", {"github": {"event_name": "workflow_dispatch"}}, {"scheduled"}),
]
for name, context, expected in links_scenarios:
    check("links.yml", name, running_jobs(links, context), expected)


# test.yml: public repos test every push to main; private repos skip push runs
# without starting a runner (ADR 0017).
def test_context(event_name, *, private):
    return {"github": {"event_name": event_name, "event": {"repository": {"private": private}}}}


test = parse_jobs(WORKFLOWS / "test.yml")
TESTS = {"renovate-presets"}
test_scenarios = [
    ("public repo, pull request", test_context("pull_request", private=False), TESTS),
    ("public repo, push to main", test_context("push", private=False), TESTS),
    ("private repo, pull request", test_context("pull_request", private=True), TESTS),
    ("private repo, push to main", test_context("push", private=True), NOTHING),
    ("private repo, workflow_dispatch", test_context("workflow_dispatch", private=True), TESTS),
]
for name, context, expected in test_scenarios:
    check("test.yml", name, running_jobs(test, context), expected)

# workflow-templates/lint.yml (the starter): its `lint` caller job decides from
# the repository visibility before a runner starts (#797). Each scenario runs
# the starter's own conditions and `with:` expressions, then feeds the inputs
# into this repository's lint.yml to get the jobs that would run. Fork pull
# requests change the upload and the zizmor gate, never the job layout.
STARTER = ROOT / "workflow-templates" / "lint.yml"


def caller_inputs(path: Path, job: str) -> dict[str, str]:
    """The active (uncommented) `with:` inputs of caller job `job`, line folding applied."""
    lines = path.read_text(encoding="utf-8").splitlines()
    inputs: dict[str, str] = {}
    key = None
    in_with = False
    for line in lines[lines.index(f"  {job}:") + 1 :]:
        if re.match(r"^  \S", line):
            break
        if line == "    with:":
            in_with = True
        elif in_with and re.match(r"^    \S", line):
            break
        elif in_with:
            match = re.match(r"^      ([A-Za-z0-9_-]+):\s*(.*)$", line)
            if match:
                key = match.group(1)
                inputs[key] = match.group(2).strip()
            elif key and line.startswith("        ") and line.strip():
                inputs[key] += " " + line.strip()
            else:
                key = None
    return inputs


def workflow_call_inputs(path: Path) -> set[str]:
    lines = path.read_text(encoding="utf-8").splitlines()
    names: set[str] = set()
    for line in lines[lines.index("    inputs:") + 1 :]:
        if re.match(r"^ {0,4}\S", line):
            break
        match = re.match(r"^      ([A-Za-z0-9_-]+):\s*$", line)
        if match:
            names.add(match.group(1))
    return names


def starter_triggers(path: Path) -> dict[str, list[str]]:
    """Event name -> the lines nested under it in the `on:` block, comments dropped."""
    lines = path.read_text(encoding="utf-8").splitlines()
    events: dict[str, list[str]] = {}
    current = None
    for line in lines[lines.index("on:") + 1 :]:
        if re.match(r"^\S", line):
            break
        if line.strip().startswith("#") or not line.strip():
            continue
        match = re.match(r"^  ([a-z_]+):\s*$", line)
        if match:
            current = match.group(1)
            events[current] = []
        elif current:
            events[current].append(line.strip())
    return events


starter = parse_jobs(STARTER)
starter_inputs = caller_inputs(STARTER, "lint")
starter_text = STARTER.read_text(encoding="utf-8")

# The trigger, concurrency, permission and identity choices stay as they were.
starter_triggers_found = starter_triggers(STARTER)
starter_invariants = {
    "subscribes to pull_request and push only": set(starter_triggers_found) == {"pull_request", "push"},
    "pull_request has no type or branch filter": starter_triggers_found.get("pull_request") == [],
    "push is limited to the $default-branch placeholder": starter_triggers_found.get("push")
    == ["branches:", "- $default-branch"],
    "cancels PR runs only": "  cancel-in-progress: ${{ github.event_name == 'pull_request' }}\n" in starter_text
    and "  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}\n" in starter_text,
    "workflow permissions are contents: read": "\npermissions:\n  contents: read\n\n" in starter_text,
    "job permissions are contents: read and security-events: write": (
        "    permissions:\n      contents: read\n      security-events: write\n    with:\n" in starter_text
    ),
    "the job is `lint` and keeps its check name": list(starter) == ["lint"]
    and not re.search(r"^    name:", starter_text, re.MULTILINE),
    "pins a released lint.yml by commit SHA": bool(
        re.search(
            r"^    uses: DevSecNinja/\.github/\.github/workflows/lint\.yml@[0-9a-f]{40} # v\d+\.\d+\.\d+$",
            starter_text,
            re.MULTILINE,
        )
    ),
    "passes only inputs that lint.yml declares": starter_inputs.keys() <= workflow_call_inputs(WORKFLOWS / "lint.yml"),
}
for name, ok in starter_invariants.items():
    if not ok:
        failures.append(f"workflow-templates/lint.yml: {name}")

# Visibility decides at the caller: these four inputs are the only expressions.
STARTER_DECIDES = ("upload-sarif", "lint-fail-on-error", "lint-zizmor-blocking", "lint-job-mode")
if {name for name, expr in starter_inputs.items() if "${{" in expr} != set(STARTER_DECIDES):
    failures.append("workflow-templates/lint.yml: the visibility-dependent inputs changed; update the scenarios")


def starter_context(
    event_name,
    *,
    visibility="public",
    private=False,
    head="same",
    repository=True,
    ref="refs/heads/main",
):
    repo = {}
    if visibility is not None:
        repo["visibility"] = visibility
    if private is not None:
        repo["private"] = private
    event: dict = {"repository": repo} if repository else {}
    if event_name == "pull_request":
        repo_of_head = {
            "same": {"full_name": "DevSecNinja/site"},
            "fork": {"full_name": "someone/site"},
            "deleted": None,
        }
        event["pull_request"] = {"head": {"repo": repo_of_head[head]}}
    return {"github": {"event_name": event_name, "event": event, "ref": ref, "repository": "DevSecNinja/site"}}


def env_value(text: str, name: str) -> str:
    """The first `name:` mapping value in a workflow's text, with YAML line folding applied."""
    lines = text.splitlines()
    for i, line in enumerate(lines):
        match = re.match(rf"^(\s+){name}:\s*(.*)$", line)
        if match:
            indent = match.group(1)
            parts = [] if match.group(2).strip() in (">-", ">", "|-", "|") else [match.group(2).strip()]
            for following in lines[i + 1 :]:
                if not following.startswith(indent + " ") or not following.strip():
                    break
                parts.append(following.strip())
            return " ".join(parts)
    raise ValueError(f"no `{name}:` in the workflow")


def tolerated_failures(jobs: dict[str, dict], text: str, running: set[str], context: dict) -> set[str]:
    """Running jobs whose ordinary linter failures don't fail the workflow."""
    tolerated = set()
    for job in running:
        condition = jobs[job]["continue-on-error"]
        if condition and truthy(Evaluator(context, True).evaluate(condition)):
            tolerated.add(job)
    if "all-linters" in running:
        # The report step fails the job on a failed step that BLOCKING_STEPS
        # names, or on any when it is empty. No ordinary linter is named.
        blocking = str(Evaluator(context, True).evaluate(env_value(text, "BLOCKING_STEPS")) or "")
        if blocking.split():
            tolerated.add("all-linters")
    return tolerated


def pinned_lint_text(sha: str) -> str | None:
    """lint.yml at the commit the starter pins, fetched when the checkout doesn't have it."""

    def show():
        return subprocess.run(
            ["git", "show", f"{sha}:.github/workflows/lint.yml"],
            cwd=ROOT,
            capture_output=True,
            encoding="utf-8",
            check=False,
        )

    result = show()
    if result.returncode != 0:
        try:
            subprocess.run(
                ["git", "fetch", "--quiet", "--depth=1", "--no-tags", "origin", sha],
                cwd=ROOT,
                capture_output=True,
                check=False,
                timeout=120,
            )
        except (subprocess.TimeoutExpired, OSError):
            return None
        result = show()
    return result.stdout if result.returncode == 0 else None


pin = re.search(r"workflows/lint\.yml@([0-9a-f]{40}) # (v\d+\.\d+\.\d+)", starter_text)
pinned_text = pinned_lint_text(pin.group(1)) if pin else None
# This repository's lint.yml gets exact expectations. The exact release the
# starter pins gets release-independent ones, so a Renovate bump of the pin
# doesn't need an edit here.
lint_sources = [("main", lint, lint_text)]
if pinned_text is not None:
    lint_sources.append((f"pinned {pin.group(2)}", parse_job_lines(pinned_text.splitlines()), pinned_text))


def reusable_context(context, decided, fail_on_error, defaults):
    reusable = lint_context(
        mode=decided.get("lint-job-mode", "auto"),
        zizmor_blocking=decided.get("lint-zizmor-blocking", False),
        fail_on_error=fail_on_error,
        defaults=defaults,
    )
    reusable["inputs"]["upload-sarif"] = decided.get("upload-sarif", defaults.get("upload-sarif"))
    reusable["github"]["event_name"] = context["github"]["event_name"]
    reusable["github"]["event"] = context["github"]["event"]
    return reusable


def starter_outcome(context, jobs, text):
    """The jobs of lint.yml that run, the inputs the starter decided, and the running jobs that tolerate a
    failing linter with those inputs and with lint.yml's default. Nothing runs when the caller job is skipped."""
    if "lint" not in running_jobs(starter, context):
        return set(), None, set(), set()
    decided = {
        name: Evaluator(context, True).evaluate(starter_inputs[name])
        for name in STARTER_DECIDES
        if name in starter_inputs
    }
    defaults = input_defaults(text)
    chosen = reusable_context(context, decided, decided.get("lint-fail-on-error", False), defaults)
    running = running_jobs(jobs, chosen)
    default = reusable_context(context, decided, False, defaults)
    return (
        running,
        decided,
        tolerated_failures(jobs, text, running, chosen),
        tolerated_failures(jobs, text, running, default),
    )


def layout_problems(running, decided, text):
    """What the pinned release must do for any lint.yml release: layout and zizmor gate follow the inputs."""
    if decided is None:
        return [] if not running else ["the caller job was skipped but lint.yml jobs ran"]
    problems = []
    if decided["lint-job-mode"] == "parallel":
        if not PER_LINTER <= running:
            problems.append("parallel mode misses per-linter jobs")
    elif running & PER_LINTER or "all-linters" not in running:
        problems.append("single mode isn't the one `all linters` job")
    if decided["lint-zizmor-blocking"]:
        if "zizmor-gate" not in running and not ("all-linters" in running and "id: zizmor-gate" in text):
            problems.append("no zizmor gate (job or step)")
    elif "zizmor-gate" in running:
        problems.append("a zizmor gate runs without lint-zizmor-blocking")
    return problems


def starter_expectation(sarif, fail, gate, mode):
    return {"upload-sarif": sarif, "lint-fail-on-error": fail, "lint-zizmor-blocking": gate, "lint-job-mode": mode}


# Where nothing is uploaded, linters fail the run and the zizmor gate is on;
# where SARIF is uploaded they only report, as lint.yml does by default.
PUBLIC = starter_expectation(True, False, False, "parallel")
PUBLIC_FORK = starter_expectation(False, True, True, "parallel")
NOT_PUBLIC = starter_expectation(False, True, True, "single")
# lint.yml on main folds the zizmor gate into `all linters`; the release the
# starter pins runs it as its own `zizmor gate` job, so a private repository
# bills one more job there (see the comment in the starter).
starter_scenarios = [
    ("public repo, pull request", starter_context("pull_request"), PER_LINTER, PUBLIC),
    ("public repo, push to the default branch", starter_context("push"), PER_LINTER, PUBLIC),
    ("public repo, push to master", starter_context("push", ref="refs/heads/master"), PER_LINTER, PUBLIC),
    ("public repo, push to trunk", starter_context("push", ref="refs/heads/trunk"), PER_LINTER, PUBLIC),
    (
        "public repo, fork pull request keeps linting without an upload",
        starter_context("pull_request", head="fork"),
        PER_LINTER | {"zizmor-gate"},
        PUBLIC_FORK,
    ),
    (
        "public repo, pull request whose fork was deleted counts as a fork",
        starter_context("pull_request", head="deleted"),
        PER_LINTER | {"zizmor-gate"},
        PUBLIC_FORK,
    ),
    (
        "private repo, pull request",
        starter_context("pull_request", visibility="private", private=True),
        SINGLE,
        NOT_PUBLIC,
    ),
    (
        "private repo, fork pull request",
        starter_context("pull_request", visibility="private", private=True, head="fork"),
        SINGLE,
        NOT_PUBLIC,
    ),
    (
        "private repo, push to the default branch",
        starter_context("push", visibility="private", private=True),
        NOTHING,
        None,
    ),
    (
        "private repo, push to master",
        starter_context("push", visibility="private", private=True, ref="refs/heads/master"),
        NOTHING,
        None,
    ),
    (
        "private repo, workflow_dispatch",
        starter_context("workflow_dispatch", visibility="private", private=True),
        SINGLE,
        NOT_PUBLIC,
    ),
    (
        "internal repo, pull request",
        starter_context("pull_request", visibility="internal", private=True),
        SINGLE,
        NOT_PUBLIC,
    ),
    ("internal repo, push", starter_context("push", visibility="internal", private=True), NOTHING, None),
    (
        "visibility missing (private says public), pull request",
        starter_context("pull_request", visibility=None),
        SINGLE,
        NOT_PUBLIC,
    ),
    ("visibility missing (private says public), push", starter_context("push", visibility=None), NOTHING, None),
    (
        "visibility and private missing, pull request: lint.yml's own auto would run one job per linter here",
        starter_context("pull_request", visibility=None, private=None),
        SINGLE,
        NOT_PUBLIC,
    ),
    ("visibility and private missing, push", starter_context("push", visibility=None, private=None), NOTHING, None),
    (
        "no repository metadata at all, pull request",
        starter_context("pull_request", repository=False),
        SINGLE,
        NOT_PUBLIC,
    ),
    ("no repository metadata at all, push", starter_context("push", repository=False), NOTHING, None),
]
for source, source_jobs, source_text in lint_sources:
    for name, context, expected_jobs, expected_inputs in starter_scenarios:
        label = f"{name} [{source}]"
        running, decided, tolerated, default_tolerated = starter_outcome(context, source_jobs, source_text)
        if source == "main":
            check("workflow-templates/lint.yml", label, running, expected_jobs)
        else:
            for problem in layout_problems(running, decided, source_text):
                failures.append(f"workflow-templates/lint.yml: {label}\n    {problem}")
        if decided != expected_inputs:
            failures.append(
                f"workflow-templates/lint.yml: {label}\n    inputs expected: {expected_inputs}\n    inputs actual:   {decided}"
            )
        if decided is None:
            continue
        # Without an upload every running job fails on a failing linter. With
        # one they report only, as lint.yml does by default (which must stay
        # report-only, or this model no longer sees the difference).
        expected_tolerated = default_tolerated if expected_inputs["upload-sarif"] else set()
        if not default_tolerated:
            failures.append(f"workflow-templates/lint.yml: {label}\n    lint.yml's default no longer only reports")
        check(
            "workflow-templates/lint.yml", f"{label}: jobs tolerating a failing linter", tolerated, expected_tolerated
        )

if failures:
    print(f"✖ {len(failures)} job-condition scenario(s) failed:", file=sys.stderr)
    for failure in failures:
        print(f"  - {failure}", file=sys.stderr)
    sys.exit(1)

starter_sources = ", ".join(source for source, _, _ in lint_sources)
print(
    f"✓ Job conditions: {len(pages_scenarios)} pages.yml, {len(lint_scenarios)} lint.yml, "
    f"{len(labeler_scenarios)} labeler.yml, {len(links_scenarios)} links.yml, "
    f"{len(test_scenarios)} test.yml and {len(starter_scenarios)} lint starter scenarios ({starter_sources}) run "
    f"exactly the expected jobs."
)
if pinned_text is None:
    print("  The pinned lint.yml release wasn't available (no git object, fetch failed): only main was checked.")
