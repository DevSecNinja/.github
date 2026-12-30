#!/usr/bin/env bash
#
# Contract test: Renovate's github-actions manager reads the version inputs of
# some setup actions as dependencies whose tags differ from the input's value:
# jdx/mise-action's `version:` (github-release-attachments on jdx/mise,
# v-prefixed tags) and the `*-version:` inputs of actions/setup-node,
# setup-python and setup-go (github-releases on actions/*-versions, tags with a
# build suffix). A digest lookup for the input's value fails with "Could not
# determine new digest for update". The shared presets must not pin digests
# for them, while every other dependency keeps the global pinDigests from
# base.json5. Evaluates the preset package rules, in the order
# .renovate/default.json5 extends them, with tests/lib/renovate-effective.jq.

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
base="$(pyjson5 --as-json "${repo_root}/.renovate/base.json5" | jq -c '{pinDigests}')"
jq -e '.pinDigests == true' <<<"${base}" >/dev/null ||
    fail "base.json5 no longer pins digests globally; this test assumes it does"

check() {
    local name="$1" dep="$2" expected="$3" result
    result="$(jq -c --argjson dep "${dep}" --argjson base "${base}" \
        -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules}")"
    jq -e "${expected}" <<<"${result}" >/dev/null || fail "${name}: unexpected effective settings ${result}"
}

dep() {
    printf '{"manager":"%s","datasource":"%s","updateType":"%s","packageName":"%s","currentValue":"%s"}' "$@"
}

check "jdx/mise-action version input" "$(dep github-actions github-release-attachments patch jdx/mise 2026.12.6)" \
    '.pinDigests == false and .enabled == true and .automerge == true'
check "annotated mise version (custom.regex)" "$(dep custom.regex github-releases patch jdx/mise 2026.12.6)" \
    '.pinDigests == false'
for package in actions/node-versions actions/python-versions actions/go-versions; do
    check "${package} version input" "$(dep github-actions github-releases minor "${package}" 24.11.1)" \
        '.pinDigests == false and .enabled == true and .automerge == true'
done
check "other github-releases action input" "$(dep github-actions github-releases minor astral-sh/uv 0.9.1)" '.pinDigests == true'
check "GitHub Action ref" "$(dep github-actions github-tags minor actions/checkout v6.1.0)" '.pinDigests == true'
check "docker image" "$(dep docker-compose docker minor docker.io/library/redis 7.4)" '.pinDigests == true'

echo "Renovate action version input digest lookups: OK"
