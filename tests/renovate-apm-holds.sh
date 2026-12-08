#!/usr/bin/env bash
#
# Contract test: this repository's renovate.json5 holds the ai-toolkit
# writing-style instruction (owner decision 2026-12-08, Humanizer section),
# and only that one: the other apm.yml dependencies keep updating. Evaluates
# the shared presets, then this repository's own package rules, with
# tests/lib/renovate-effective.jq. The tag-pin custom manager in
# .renovate/customManagers.json5 must not see the held line either, or it
# would propose the bump under the bare owner/repo name.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v pyjson5 >/dev/null 2>&1 || fail "'pyjson5' not found on PATH. Run via 'mise run test'."

held="DevSecNinja/ai-toolkit/.apm/instructions/writing-style.instructions.md"

mapfile -t presets < <(
    pyjson5 --as-json "${repo_root}/renovate.json5" |
        jq -r '.extends[] | select(startswith("github>DevSecNinja/.github//.renovate/")) | ltrimstr("github>DevSecNinja/.github//.renovate/")' |
        tr -d '\r'
)
[ "${#presets[@]}" -gt 0 ] || fail "renovate.json5 extends no .renovate presets"

rules="$(
    for preset in "${presets[@]}"; do
        pyjson5 --as-json "${repo_root}/.renovate/${preset}" | jq '.packageRules // []'
    done
    pyjson5 --as-json "${repo_root}/renovate.json5" | jq '.packageRules // []'
)"
rules="$(jq -s 'add' <<<"${rules}")"

check() {
    local name="$1" dep="$2" expected="$3" result
    result="$(jq -c --argjson dep "${dep}" --argjson base '{}' \
        -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules}")"
    jq -e "${expected}" <<<"${result}" >/dev/null || fail "${name}: unexpected effective settings ${result}"
}

dep() {
    printf '{"manager":"apm","datasource":"github-tags","updateType":"%s","packageName":"%s","depName":"%s","currentValue":"v0.9.1"}' \
        "$1" "$2" "$2"
}

check "held writing-style minor" "$(dep minor "${held}")" '.enabled == false'
check "held writing-style digest pin" "$(dep pinDigest "${held}")" '.enabled == false'
check "skill keeps updating" "$(dep minor DevSecNinja/ai-toolkit/.apm/skills/renovate-triage-and-merge)" '.enabled == true'
check "conventions keep updating" \
    "$(dep minor DevSecNinja/ai-toolkit/.apm/instructions/devsecninja-conventions.instructions.md)" '.enabled == true'

# The held line must be a commit pin, which the tag-pin custom manager skips.
line="$(grep -F -- "${held}#" "${repo_root}/apm.yml")" || fail "apm.yml has no ${held} pin"
pattern="$(
    pyjson5 --as-json "${repo_root}/.renovate/customManagers.json5" |
        jq -r '.customManagers[] | select(.managerFilePatterns | index("/(^|/)apm\\.yml$/")) | .matchStrings[0]'
)"
LINE="${line}" PATTERN="${pattern}" python3 - <<'PY' || fail "the tag-pin custom manager matches the held line: ${line}"
import os
import re
import sys

pattern = re.compile(os.environ["PATTERN"].replace("(?<", "(?P<"))
sys.exit(1 if pattern.search(os.environ["LINE"]) else 0)
PY
[[ "${line}" =~ \#[0-9a-f]{40}[[:space:]]+\#[[:space:]]v[0-9] ]] ||
    fail "the held line must pin a full commit with its tag as a comment: ${line}"

echo "Renovate holds the ai-toolkit writing-style instruction: OK"
