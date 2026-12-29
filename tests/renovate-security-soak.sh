#!/usr/bin/env bash
#
# Contract test: security fixes soak for 5 days, and images without a trusted
# release timestamp keep their pr-cooldown soak.
#
# Renovate turns each vulnerability alert (GitHub or OSV) into a package rule
# that carries `vulnerabilityAlerts` as `force`, and mergeChildConfig re-applies
# `force` after every merge, so those settings beat every package rule. A
# `minimumReleaseAgeBehaviour` there would override the docker-gated rule's
# timestamp-optional (ADR 0005) and leave every security fix for a registry
# without a release timestamp pending forever. The strict behaviour therefore
# comes from the top level of base.json5. Evaluates the preset package rules,
# in the order .renovate/default.json5 extends them, with
# tests/lib/renovate-effective.jq, then applies the forced block.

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
base_json="$(pyjson5 --as-json "${repo_root}/.renovate/base.json5" | tr -d '\r')"

jq -e '.minimumReleaseAgeBehaviour == "timestamp-required"' <<<"${base_json}" >/dev/null ||
    fail "base.json5 must set minimumReleaseAgeBehaviour: timestamp-required at the top level"
jq -e '.vulnerabilityAlerts.minimumReleaseAge == "5 days"' <<<"${base_json}" >/dev/null ||
    fail "base.json5 vulnerabilityAlerts must soak security fixes for 5 days"
jq -e '.vulnerabilityAlerts | has("minimumReleaseAgeBehaviour") | not' <<<"${base_json}" >/dev/null ||
    fail "base.json5 vulnerabilityAlerts must not set minimumReleaseAgeBehaviour: it is forced over the docker-gated rule's timestamp-optional"

update_base="$(jq -c '{minimumReleaseAge, minimumReleaseAgeBehaviour}' <<<"${base_json}")"
forced="$(jq -c '.vulnerabilityAlerts' <<<"${base_json}")"

check() {
    local name="$1" alert="$2" dep="$3" expected="$4" result
    result="$(jq -c --argjson dep "${dep}" --argjson base "${update_base}" \
        -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules}")"
    if [ "${alert}" = alert ]; then
        result="$(jq -c --argjson force "${forced}" '. + ($force | with_entries(select(.key | IN("enabled", "groupName", "minimumReleaseAge", "minimumReleaseAgeBehaviour", "additionalBranchPrefix"))))' <<<"${result}")"
    fi
    jq -e "${expected}" <<<"${result}" >/dev/null || fail "${name}: unexpected effective settings ${result}"
}

dep() {
    printf '{"manager":"%s","datasource":"%s","updateType":"%s","packageName":"%s","currentValue":"%s"}' "$@"
}

strict_5d='.minimumReleaseAge == "5 days" and .minimumReleaseAgeBehaviour == "timestamp-required" and .additionalBranchPrefix == null'
gated='.minimumReleaseAgeBehaviour == "timestamp-optional" and .additionalBranchPrefix == "docker-gated-" and .groupName == null'

# Security fixes with a release timestamp: 5-day soak, timestamp required.
check "npm security fix" alert "$(dep npm npm patch maplibre-gl 6.12.0)" "${strict_5d}"
check "action security fix" alert "$(dep github-actions github-tags minor actions/checkout v4.2.0)" "${strict_5d}"
check "Docker Hub security fix" alert "$(dep docker-compose docker minor nginx 1.27.0)" "${strict_5d}"
check "own release security fix" alert "$(dep github-actions github-tags minor DevSecNinja/.github v1.2.0)" "${strict_5d}"

# Images without a release timestamp: still opened, still gated by pr-cooldown.
check "ghcr.io security fix" alert "$(dep docker-compose docker minor ghcr.io/example/app 1.2.0)" "${gated}"
check "dhi.io security fix" alert "$(dep docker-compose docker patch dhi.io/python 3.13.1)" "${gated}"

# Ordinary updates keep the 14-day soak and the gate.
check "github-releases update" plain "$(dep regex github-releases minor cli/cli v2.60.0)" '.minimumReleaseAge == "14 days" and .minimumReleaseAgeBehaviour == "timestamp-required"'
check "ghcr.io update" plain "$(dep docker-compose docker minor ghcr.io/example/app 1.2.0)" "${gated}"

echo "Renovate security fixes soak for 5 days; gated images keep pr-cooldown: OK"
