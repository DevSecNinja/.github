#!/usr/bin/env bash
#
# Contract test: Renovate's apm manager writes apm.lock.yaml with the APM in
# `constraints.apm` (.renovate/base.json5), and apm-materialize.yml with
# `apm_cli_version`. The two must be the same version, and both must carry the
# same `renovate:` annotation so Renovate updates them in one PR. The custom
# manager for the .renovate presets must extract the constraint.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
base="${repo_root}/.renovate/base.json5"
workflow="${repo_root}/.github/workflows/apm-materialize.yml"

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v pyjson5 >/dev/null 2>&1 || fail "'pyjson5' not found on PATH. Run via 'mise run test'."

constraint="$(pyjson5 --as-json "${base}" | jq -r '.constraints.apm // empty')"
[ -n "${constraint}" ] || fail "base.json5 sets no constraints.apm"

pinned="$(sed -n 's/^[[:space:]]*apm_cli_version:[[:space:]]*"\([^"]*\)".*/\1/p' "${workflow}")"
[ "${pinned}" = "${constraint}" ] ||
    fail "constraints.apm (${constraint}) and apm_cli_version in apm-materialize.yml (${pinned:-none}) must match"

grep -Fq '# renovate: datasource=pypi depName=apm-cli' <<<"$(grep -B1 -E '^[[:space:]]*apm_cli_version:' "${workflow}")" ||
    fail "apm_cli_version in apm-materialize.yml must be annotated '# renovate: datasource=pypi depName=apm-cli'"

pattern="$(
    pyjson5 --as-json "${repo_root}/.renovate/customManagers.json5" |
        jq -r '.customManagers[] | select(.managerFilePatterns | index("/(^|/)\\.renovate/[^/]+\\.json5$/")) | .matchStrings[0]'
)"
[ -n "${pattern}" ] || fail "no custom manager for the .renovate presets"

PATTERN="${pattern}" BASE="${base}" CONSTRAINT="${constraint}" python3 - <<'PY'
import os
import re
import sys

# Renovate uses JavaScript named groups; Python spells them (?P<name>...).
pattern = re.compile(os.environ["PATTERN"].replace("(?<", "(?P<"))
with open(os.environ["BASE"], encoding="utf-8") as base:
    matches = [m.groupdict() for m in pattern.finditer(base.read())]
want = {"datasource": "pypi", "depName": "apm-cli", "currentValue": os.environ["CONSTRAINT"]}
if want not in matches:
    sys.exit(f"error: the .renovate preset manager extracts {matches}, not {want}")
PY

echo "Renovate APM constraint matches apm-materialize ${constraint}: OK"
