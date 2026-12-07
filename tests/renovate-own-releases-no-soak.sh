#!/usr/bin/env bash
#
# Contract test: DevSecNinja/.github is our own repository, so its releases
# (reusable workflows, composite actions) skip the shared 14-day release-age
# soak. Majors still need review: no automerge and the `merge: manual` label.
# Other dependencies keep the soak. Evaluates the preset package rules, in the
# order .renovate/default.json5 extends them, with
# tests/lib/renovate-effective.jq. See ADR 0004.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v pyjson5 >/dev/null 2>&1 || fail "'pyjson5' not found on PATH. Run via 'mise run test'."

mapfile -t presets < <(
    pyjson5 --as-json "${repo_root}/.renovate/default.json5" |
        jq -r '.extends[] | select(startswith("github>DevSecNinja/.github//.renovate/")) | ltrimstr("github>DevSecNinja/.github//.renovate/")' |
        tr -d '\r'
)
[ "${#presets[@]}" -gt 0 ] || fail ".renovate/default.json5 extends no .renovate presets"

rules="$(
    for preset in "${presets[@]}"; do
        pyjson5 --as-json "${repo_root}/.renovate/${preset}" | jq '.packageRules // []'
    done | jq -s 'add'
)"
base="$(pyjson5 --as-json "${repo_root}/.renovate/base.json5" | jq -c '{minimumReleaseAge}')"
jq -e '.minimumReleaseAge != null and .minimumReleaseAge != "0"' <<<"${base}" >/dev/null ||
    fail "base.json5 no longer sets a release-age soak; this test assumes one"
soak="$(jq -r '.minimumReleaseAge' <<<"${base}")"

check() {
    local name="$1" dep="$2" expected="$3" result
    result="$(jq -c --argjson dep "${dep}" --argjson base "${base}" \
        -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules}")"
    jq -e --arg soak "${soak}" "${expected}" <<<"${result}" >/dev/null || fail "${name}: unexpected effective settings ${result}"
}

dep() {
    printf '{"manager":"%s","datasource":"%s","updateType":"%s","packageName":"%s","currentValue":"%s"}' "$@"
}

own='.minimumReleaseAge == "0"'
reviewed='(.automerge == true | not) and (.labels | index("merge: manual"))'

check "own reusable workflow minor" "$(dep github-actions github-tags minor DevSecNinja/.github v4.1.0)" \
    "${own} and .automerge == true"
check "own reusable workflow patch" "$(dep github-actions github-tags patch DevSecNinja/.github v4.1.0)" \
    "${own} and .automerge == true"
check "own release via github-releases" "$(dep custom.regex github-releases minor DevSecNinja/.github v4.1.0)" \
    "${own} and .automerge == true"
check "own reusable workflow major" "$(dep github-actions github-tags major DevSecNinja/.github v4.1.0)" \
    "${own} and ${reviewed}"

# Everything else keeps the soak; third-party majors stay reviewed too.
check "third-party action minor" "$(dep github-actions github-tags minor actions/checkout v6.1.0)" \
    '.minimumReleaseAge == $soak'
check "third-party action major" "$(dep github-actions github-tags major actions/checkout v6.1.0)" \
    ".minimumReleaseAge == \$soak and ${reviewed}"
check "other DevSecNinja repository" "$(dep github-actions github-tags minor DevSecNinja/ai-toolkit v0.12.0)" \
    '.minimumReleaseAge == $soak'

echo "DevSecNinja/.github releases skip the soak: OK"
