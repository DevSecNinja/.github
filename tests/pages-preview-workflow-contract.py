# /// script
# requires-python = ">=3.9"
# dependencies = ["pyyaml==6.0.4"]
# ///
"""The trusted Pages preview workflows keep their security contract.

pages-preview-publish.yml and pages-preview-cleanup.yml run in a repository's
default-branch context while handling the output of a pull request build, so
they must not drift from these rules:

- minimal permissions per job: no pages, id-token, deployments or other write
  grants, and `pull-requests: write` only on the comment jobs;
- Cloudflare credentials and the deployment environment only in the deploy and
  cleanup jobs, which share one concurrency group that never cancels midway;
- no checkout of the pull request: the only checkout fetches this repository's
  scripts at the pinned workflow commit without persisted credentials;
- no dependency installation, and every external action pinned to a full SHA;
- the caller owns the project and tool versions (ADR 0001): no defaults;
- every output and `needs` reference points at a job output that exists, and
  every helper command the steps run exists.

Broken copies are checked too, to prove the test bites.
"""

from __future__ import annotations

import copy
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"
sys.path.insert(0, str(ROOT / "scripts" / "pages" / "preview"))

PINNED = re.compile(r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}$")
OUTPUT_REF = re.compile(r"needs\.([\w-]+)\.outputs\.([\w-]+)")
JOB_OUTPUT_REF = re.compile(r"jobs\.([\w-]+)\.outputs\.([\w-]+)")
HELPER_STEP = re.compile(r'python3 "\$\{RUNNER_TEMP\}/devsecninja-pages/scripts/pages/preview/main\.py" ([\w-]+)')
MOVE_STEP = re.compile(r'mv \.devsecninja-pages "\$\{RUNNER_TEMP\}/devsecninja-pages"')
INSTALL = re.compile(r"\b(npm|npx|pnpm|yarn|pip3?|uv|apt(-get)?|brew|curl|wget|gh)\b")
PULL_REQUEST_REF = re.compile(
    r"github\.(head_ref|base_ref)|pull_request\.head|workflow_run\.(head_|pull_requests)|refs/pull/", re.IGNORECASE
)
CLOUDFLARE_SECRET = re.compile(r"secrets\.CLOUDFLARE_")
ANY_SECRET = re.compile(r"secrets\.(?!GITHUB_TOKEN\b|CLOUDFLARE_(?:API_TOKEN|ACCOUNT_ID)\b)\w+")

PUBLISH = "pages-preview-publish.yml"
CLEANUP = "pages-preview-cleanup.yml"

PERMISSIONS = {
    PUBLISH: {
        "resolve": {"actions": "read", "contents": "read", "pull-requests": "read"},
        "stage": {"actions": "read", "contents": "read"},
        "deploy": {"contents": "read", "pull-requests": "read"},
        "verify": {"contents": "read"},
        "comment": {"contents": "read", "pull-requests": "write"},
    },
    CLEANUP: {
        "cleanup": {"contents": "read", "pull-requests": "read"},
        "finalize-comment": {"contents": "read", "pull-requests": "write"},
    },
}
CREDENTIAL_JOBS = {PUBLISH: {"deploy"}, CLEANUP: {"cleanup"}}
REQUIRED_INPUTS = {
    PUBLISH: {
        "run-id",
        "run-attempt",
        "build-workflow-path",
        "artifact-name",
        "cloudflare-project-name",
        "wrangler-version",
        "deployment-environment",
    },
    CLEANUP: {"pull-request-number", "action", "cloudflare-project-name", "deployment-environment"},
}


def trigger(workflow: dict) -> dict:
    # PyYAML reads the bare key `on` as the boolean True.
    return workflow.get("on") if "on" in workflow else workflow.get(True)


def text(value) -> str:
    return yaml.safe_dump(value, default_flow_style=False)


def commands() -> set:
    from pagespreview import cli

    return set(cli.COMMANDS)


def problems(name: str, workflow: dict, known_commands: set) -> list[str]:
    found: list[str] = []
    jobs = workflow.get("jobs") or {}

    if list((trigger(workflow) or {}).keys()) != ["workflow_call"]:
        found.append(f"{name}: must be triggered by workflow_call only")
    if workflow.get("permissions") != {}:
        found.append(f"{name}: top-level permissions must be {{}}")

    wanted = PERMISSIONS[name]
    if set(jobs) != set(wanted):
        found.append(f"{name}: jobs are {sorted(jobs)}, expected {sorted(wanted)}")

    inputs = (trigger(workflow) or {}).get("workflow_call", {}).get("inputs", {})
    for key in sorted(REQUIRED_INPUTS[name]):
        spec = inputs.get(key)
        if not spec or spec.get("required") is not True or "default" in spec:
            found.append(f"{name}: input '{key}' must be required with no default (ADR 0001)")
    for key, spec in inputs.items():
        if spec.get("type") != "string":
            found.append(f"{name}: input '{key}' must be a string")
        if re.search(r"version|tag", key) and "default" in spec:
            found.append(f"{name}: version input '{key}' must not have a default (ADR 0001)")

    for secret, spec in (trigger(workflow).get("workflow_call", {}).get("secrets") or {}).items():
        if spec.get("required") is not False:
            found.append(f"{name}: secret '{secret}' must be optional so the environment can supply it")

    for job_id, job in jobs.items():
        where = f"{name}: job '{job_id}'"
        if job.get("permissions") != wanted.get(job_id):
            found.append(f"{where} permissions are {job.get('permissions')}, expected {wanted.get(job_id)}")
        for permission, level in (job.get("permissions") or {}).items():
            if level == "write" and not (job_id in {"comment", "finalize-comment"} and permission == "pull-requests"):
                found.append(f"{where} must not have {permission}: write")
        if "runs-on" in job and job["runs-on"] != "ubuntu-24.04":
            found.append(f"{where} must run on a GitHub-hosted ubuntu-24.04 runner")
        if "timeout-minutes" not in job:
            found.append(f"{where} has no timeout-minutes")

        body = text(job)
        holds_credentials = job_id in CREDENTIAL_JOBS[name]
        if holds_credentials != bool(CLOUDFLARE_SECRET.search(body)):
            found.append(f"{where}: Cloudflare credentials belong to exactly the {sorted(CREDENTIAL_JOBS[name])} job")
        if holds_credentials != ("environment" in job):
            found.append(f"{where}: only the credential job may declare an environment")
        if holds_credentials and job.get("environment") != "${{ inputs.deployment-environment }}":
            found.append(f"{where}: the environment must come from inputs.deployment-environment")
        for secret in ANY_SECRET.findall(body):
            found.append(f"{where} reads a secret other than the token: {secret}")
        if PULL_REQUEST_REF.search(body):
            found.append(f"{where} references a pull request ref or head")

        concurrency = job.get("concurrency")
        if concurrency is not None and concurrency.get("cancel-in-progress") is not False:
            found.append(f"{where}: cancel-in-progress must be false")
        if concurrency is not None and concurrency.get("queue") != "max":
            found.append(f"{where}: waiting jobs must queue (queue: max) so a removal or comment is never replaced")

        steps = job.get("steps") or []
        for number, step in enumerate(steps, 1):
            label = f"{where} step {number}"
            uses = step.get("uses")
            if uses and not PINNED.match(uses):
                found.append(f"{label}: '{uses}' is not pinned to a full commit SHA")
            if uses and uses.startswith("actions/checkout@"):
                options = step.get("with") or {}
                if (
                    options.get("repository") != "${{ job.workflow_repository }}"
                    or options.get("ref") != "${{ job.workflow_sha }}"
                    or options.get("persist-credentials") is not False
                    or options.get("path") != ".devsecninja-pages"
                ):
                    found.append(f"{label}: the only checkout fetches the workflow's own scripts, without credentials")
            if "setup" in (uses or "") or "cache" in (uses or "").split("@")[0]:
                found.append(f"{label}: no toolchain setup or cache restoration")
            run = step.get("run")
            if run:
                # The whole step must be exactly the move or one helper call, so no extra command can ride along.
                command = run.strip()
                match = HELPER_STEP.fullmatch(command)
                if not match and not MOVE_STEP.fullmatch(command):
                    found.append(f"{label}: run steps may only move the scripts or call the helper: {run!r}")
                if match and match.group(1) not in known_commands:
                    found.append(f"{label}: unknown helper command '{match.group(1)}'")
                if INSTALL.search(run):
                    found.append(f"{label}: no installation or network tools in run steps")
        if steps and "environment" in job and steps[0].get("uses", "").split("@")[0] != "actions/checkout":
            found.append(f"{where}: the first step must fetch the trusted scripts")

    for job_id, job in jobs.items():
        for ref_job, ref_output in OUTPUT_REF.findall(text(job)):
            if ref_output not in ((jobs.get(ref_job) or {}).get("outputs") or {}):
                found.append(f"{name}: job '{job_id}' reads missing output {ref_job}.{ref_output}")
    for key, spec in ((trigger(workflow) or {}).get("workflow_call", {}).get("outputs") or {}).items():
        for ref_job, ref_output in JOB_OUTPUT_REF.findall(spec.get("value", "")):
            if ref_output not in ((jobs.get(ref_job) or {}).get("outputs") or {}):
                found.append(f"{name}: workflow output '{key}' reads missing output {ref_job}.{ref_output}")
    return found


def deploy_job_problems(name: str, workflow: dict) -> list[str]:
    jobs = workflow.get("jobs") or {}
    found: list[str] = []
    if name == PUBLISH:
        deploy = jobs["deploy"]
        wrangler = [s for s in deploy["steps"] if str(s.get("uses", "")).startswith("cloudflare/wrangler-action@")]
        if len(wrangler) != 1:
            found.append(f"{name}: the deploy job must have exactly one wrangler step")
        else:
            options = wrangler[0].get("with") or {}
            if "gitHubToken" in options or "workingDirectory" in options:
                found.append(f"{name}: wrangler gets no GitHub token and no working directory")
            if "--commit-dirty=false" not in options.get("command", "") or "pages deploy" not in options["command"]:
                found.append(f"{name}: the wrangler command must be a clean `pages deploy`")
            if not options.get("wranglerVersion", "").startswith("${{ inputs.wrangler-version"):
                found.append(f"{name}: wrangler must be pinned by the caller's wrangler-version")
            if wrangler[0].get("if") != "${{ steps.preflight.outputs.proceed == 'true' }}":
                found.append(f"{name}: the wrangler step must run only when the preflight says to proceed")
        names = [s.get("name", "") for s in deploy["steps"]]
        if not any(n.startswith("Check the staged") for n in names):
            found.append(f"{name}: the deploy job must check the staged site before uploading")
        found += staged_artifact_problems(name, jobs)
        comment_step = next((s for s in jobs["comment"]["steps"] if s.get("id") == "comment"), {})
        if (comment_step.get("env") or {}).get("CLOSE_MARK") != "${{ needs.resolve.outputs.close-mark }}":
            found.append(f"{name}: the comment job must compare the close mark the resolve job read")
        for job_id in ("stage", "verify", "resolve"):
            if "concurrency" in jobs[job_id]:
                found.append(f"{name}: only deploy and comment serialize ('{job_id}' must not)")
    return found


def staged_artifact_problems(name: str, jobs: dict) -> list[str]:
    """The staged site is exchanged by artifact ID under a name scoped to the project and source artifact."""
    found: list[str] = []
    uploads = [s for s in jobs["stage"]["steps"] if str(s.get("uses", "")).startswith("actions/upload-artifact@")]
    downloads = [s for s in jobs["deploy"]["steps"] if str(s.get("uses", "")).startswith("actions/download-artifact@")]
    if len(uploads) != 1 or len(downloads) != 1:
        return [f"{name}: stage uploads and deploy downloads exactly one staged artifact"]
    upload, download = uploads[0], downloads[0]
    artifact_name = (upload.get("with") or {}).get("name", "")
    for needed in ("inputs.cloudflare-project-name", "needs.resolve.outputs.artifact-id"):
        if not re.search(r"\$\{\{\s*" + re.escape(needed) + r"\s*\}\}", artifact_name):
            found.append(f"{name}: the staged artifact name must evaluate {needed}")
    if (upload.get("with") or {}).get("overwrite"):
        found.append(f"{name}: the staged artifact must never be overwritten")
    output = str((jobs["stage"].get("outputs") or {}).get("staged-artifact-id", "")).strip()
    if not upload.get("id") or output != "${{ steps." + str(upload.get("id")) + ".outputs.artifact-id }}":
        found.append(f"{name}: stage must publish the uploaded artifact ID as an evaluated expression")
    options = download.get("with") or {}
    if options.get("artifact-ids") != "${{ needs.stage.outputs.staged-artifact-id }}" or "name" in options:
        found.append(f"{name}: deploy must download the staged artifact by the ID that stage uploaded")
    return found


def concurrency_group(job: dict) -> str:
    group = job["concurrency"]["group"]
    return group.replace("needs.resolve.outputs.pr-number", "inputs.pull-request-number")


failures: list[str] = []
known = commands()
loaded: dict = {}
for filename in (PUBLISH, CLEANUP):
    path = WORKFLOWS / filename
    if not path.is_file():
        failures.append(f"{filename} is missing")
        continue
    loaded[filename] = yaml.safe_load(path.read_text(encoding="utf-8"))
    failures += problems(filename, loaded[filename], known)
    failures += deploy_job_problems(filename, loaded[filename])

if len(loaded) == 2:
    publish_group = concurrency_group(loaded[PUBLISH]["jobs"]["deploy"])
    cleanup_group = concurrency_group(loaded[CLEANUP]["jobs"]["cleanup"])
    if publish_group != cleanup_group:
        failures.append(f"deploy and cleanup must share a concurrency group: {publish_group!r} vs {cleanup_group!r}")
    publish_comment = concurrency_group(loaded[PUBLISH]["jobs"]["comment"])
    cleanup_comment = concurrency_group(loaded[CLEANUP]["jobs"]["finalize-comment"])
    if publish_comment != cleanup_comment or publish_comment == publish_group:
        failures.append("comment jobs must share one group that differs from the deployment group")

    def mutate(filename: str, change) -> dict:
        copied = copy.deepcopy(loaded[filename])
        change(copied)
        return copied

    publish = PUBLISH
    cleanup = CLEANUP
    broken = {
        "write permission": (publish, lambda w: w["jobs"]["deploy"]["permissions"].update({"pages": "write"})),
        "id-token": (publish, lambda w: w["jobs"]["comment"]["permissions"].update({"id-token": "write"})),
        "secret in verify": (
            publish,
            lambda w: (
                w["jobs"]["verify"]["steps"][-1]
                .setdefault("env", {})
                .update({"X": "${{ secrets.CLOUDFLARE_API_TOKEN }}"})
            ),
        ),
        "environment on stage": (publish, lambda w: w["jobs"]["stage"].update({"environment": "preview"})),
        "default for the version": (
            publish,
            lambda w: trigger(w)["workflow_call"]["inputs"]["wrangler-version"].update({"default": "4.0.0"}),
        ),
        "unpinned action": (publish, lambda w: w["jobs"]["stage"]["steps"][0].update({"uses": "actions/checkout@v7"})),
        "pull request checkout": (
            publish,
            lambda w: w["jobs"]["stage"]["steps"][0]["with"].update({"ref": "${{ github.head_ref }}"}),
        ),
        "persisted credentials": (
            publish,
            lambda w: w["jobs"]["deploy"]["steps"][0]["with"].update({"persist-credentials": True}),
        ),
        "cancel midway": (
            publish,
            lambda w: w["jobs"]["deploy"]["concurrency"].update({"cancel-in-progress": True}),
        ),
        "replaceable pending cleanup": (
            cleanup,
            lambda w: w["jobs"]["cleanup"]["concurrency"].pop("queue"),
        ),
        "replaceable pending comment": (
            publish,
            lambda w: w["jobs"]["comment"]["concurrency"].update({"queue": "single"}),
        ),
        "install step": (
            publish,
            lambda w: w["jobs"]["stage"]["steps"].insert(2, {"name": "x", "run": "npm install"}),
        ),
        "unknown helper command": (
            publish,
            lambda w: w["jobs"]["stage"]["steps"][-2].update(
                {"run": 'python3 "${RUNNER_TEMP}/devsecninja-pages/scripts/pages/preview/main.py" nope'}
            ),
        ),
        "wrangler token": (
            publish,
            lambda w: next(s for s in w["jobs"]["deploy"]["steps"] if str(s.get("uses", "")).startswith("cloudflare/"))[
                "with"
            ].update({"gitHubToken": "${{ github.token }}"}),
        ),
        "missing output": (publish, lambda w: w["jobs"]["resolve"]["outputs"].pop("head-sha")),
        "comment without the close mark": (
            publish,
            lambda w: next(s for s in w["jobs"]["comment"]["steps"] if s.get("id") == "comment")["env"].pop(
                "CLOSE_MARK"
            ),
        ),
        "helper call with a trailing command": (
            publish,
            lambda w: w["jobs"]["stage"]["steps"][-2].update(
                {"run": w["jobs"]["stage"]["steps"][-2]["run"] + "; echo extra"}
            ),
        ),
        "command before the helper call": (
            publish,
            lambda w: w["jobs"]["stage"]["steps"][-2].update(
                {"run": "echo extra; " + w["jobs"]["stage"]["steps"][-2]["run"]}
            ),
        ),
        "move with a trailing command": (
            publish,
            lambda w: w["jobs"]["stage"]["steps"][1].update(
                {"run": w["jobs"]["stage"]["steps"][1]["run"] + " && echo x"}
            ),
        ),
        "ungated wrangler": (
            publish,
            lambda w: next(
                s for s in w["jobs"]["deploy"]["steps"] if str(s.get("uses", "")).startswith("cloudflare/")
            ).pop("if"),
        ),
        "download by name": (
            publish,
            lambda w: next(
                s
                for s in w["jobs"]["deploy"]["steps"]
                if str(s.get("uses", "")).startswith("actions/download-artifact@")
            )["with"].update({"name": "pages-preview-staged"}),
        ),
        "unscoped staged name": (
            publish,
            lambda w: next(
                s for s in w["jobs"]["stage"]["steps"] if str(s.get("uses", "")).startswith("actions/upload-artifact@")
            )["with"].update({"name": "pages-preview-staged"}),
        ),
        "literal staged name": (
            publish,
            lambda w: next(
                s for s in w["jobs"]["stage"]["steps"] if str(s.get("uses", "")).startswith("actions/upload-artifact@")
            )["with"].update(
                {"name": "pages-preview-staged-inputs.cloudflare-project-name-needs.resolve.outputs.artifact-id"}
            ),
        ),
        "literal staged output": (
            publish,
            lambda w: w["jobs"]["stage"]["outputs"].update({"staged-artifact-id": "steps.upload.outputs.artifact-id"}),
        ),
        "split concurrency": (
            CLEANUP,
            lambda w: w["jobs"]["cleanup"]["concurrency"].update({"group": "pages-preview-other"}),
        ),
        "write on cleanup": (CLEANUP, lambda w: w["jobs"]["cleanup"]["permissions"].update({"contents": "write"})),
        "public trigger": (CLEANUP, lambda w: w.update({True: {"pull_request": None}})),
    }
    for case, (filename, change) in broken.items():
        copied = mutate(filename, change)
        found = problems(filename, copied, known) + deploy_job_problems(filename, copied)
        group = concurrency_group(copied["jobs"]["cleanup"]) if filename == CLEANUP else None
        split = filename == CLEANUP and group != publish_group
        if not found and not split:
            failures.append(f"self-test: the '{case}' copy should fail")

if failures:
    print(f"✖ {len(failures)} Pages preview workflow contract problem(s):", file=sys.stderr)
    for failure in failures:
        print(f"  - {failure}", file=sys.stderr)
    sys.exit(1)

print("✓ Pages preview workflows: permissions, credentials, checkout, pins and wiring hold the contract.")
