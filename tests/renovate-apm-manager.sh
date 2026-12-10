#!/usr/bin/env bash
#
# Checks the Renovate custom manager for apm.yml tag pins: whole-package and
# subpath pins must both resolve to the owner/repo that the github-tags
# datasource looks up, every tag pin in this repository's apm.yml must match,
# and commit pins (Renovate's apm manager's) must not.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
custom_managers="${repo_root}/.renovate/customManagers.json5"

if ! command -v pyjson5 >/dev/null 2>&1; then
    echo "error: 'pyjson5' not found on PATH. Run via 'mise run test'." >&2
    exit 1
fi

pattern="$(
    pyjson5 --as-json "${custom_managers}" |
        jq -r '.customManagers[]
            | select(.managerFilePatterns | index("/(^|/)apm\\.yml$/"))
            | .matchStrings[0]'
)"
[ -n "${pattern}" ] || {
    echo "error: no apm.yml custom manager in ${custom_managers}" >&2
    exit 1
}

PATTERN="${pattern}" APM_YML="${repo_root}/apm.yml" python3 - <<'PY'
import os
import re
import sys

# Renovate uses JavaScript named groups; Python spells them (?P<name>...).
pattern = re.compile(os.environ["PATTERN"].replace("(?<", "(?P<"))

cases = {
    "  - DevSecNinja/ai-toolkit#v0.9.1": ("DevSecNinja/ai-toolkit", "v0.9.1"),
    "  - DevSecNinja/ai-toolkit/.apm/skills/renovate-triage-and-merge#v0.9.1": (
        "DevSecNinja/ai-toolkit",
        "v0.9.1",
    ),
    "  - DevSecNinja/ai-toolkit/.apm/instructions/writing-style.instructions.md#v1.2.3": (
        "DevSecNinja/ai-toolkit",
        "v1.2.3",
    ),
    # SHA pins are Renovate's digest business, not this manager's.
    "  - github/awesome-copilot/agents/x.agent.md#3e36d367091a1e67b77974cade6f1aa48bc77a81": None,
}

errors = []
for line, want in cases.items():
    match = pattern.search(line)
    got = (match["depName"], match["currentValue"]) if match else None
    if got != want:
        errors.append(f"{line.strip()}: want {want}, got {got}")

with open(os.environ["APM_YML"], encoding="utf-8") as apm_yml:
    deps = [line for line in apm_yml if re.match(r"^\s*-\s+[^\s#]+/[^\s#]+.*#", line)]
if not deps:
    errors.append("apm.yml has no pinned dependencies")
# Tag pins (#vX.Y.Z) belong to this manager; commit pins (#<sha> # vX.Y.Z) to
# Renovate's own apm manager, which writes them, so this one must skip them.
for line in deps:
    match = pattern.search(line)
    ref = line.strip().removeprefix("- ").split("#")[0]
    owner_repo = "/".join(ref.split("/")[:2])
    # The pin is the whole ref right after the dependency path, not anything in
    # a trailing comment.
    pin = re.match(r"^\s*-\s+[^\s#]+#(\S*)", line)[1]
    if re.fullmatch(r"v[0-9]\S*", pin):
        if not match or match["depName"] != owner_repo:
            errors.append(f"apm.yml pin not tracked as {owner_repo}: {line.strip()}")
    elif re.fullmatch(r"[0-9a-f]{40}", pin):
        if match:
            errors.append(f"apm.yml commit pin matched by the tag-pin manager: {line.strip()}")
    else:
        errors.append(f"apm.yml pin is neither a #vX.Y.Z tag nor a full commit: {line.strip()}")

if errors:
    print("error: apm.yml Renovate manager:\n  " + "\n  ".join(errors), file=sys.stderr)
    sys.exit(1)
PY

echo "renovate apm.yml manager: OK"
