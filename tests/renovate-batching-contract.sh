#!/usr/bin/env bash
#
# Contract test for batching Renovate updates (ADR 0010).
#
# The weekly all-non-major group is only safe because of rule ORDER across the
# preset files: it must override the specific groups (so non-major updates
# land in one PR) and be overridden by rules that need their own branch —
# above all the docker-gated rule, whose pr-cooldown soak (ADR 0005) is keyed
# on the `renovate/docker-gated-` branch prefix. A gated dependency that slips
# into the group would auto-merge with no soak at all.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
renovate_dir="${repo_root}/.renovate"

if ! command -v pyjson5 >/dev/null 2>&1; then
    echo "error: 'pyjson5' not found on PATH. Run via 'mise run test'." >&2
    exit 1
fi

fail() {
    echo "error: $*" >&2
    exit 1
}

to_json() {
    pyjson5 --as-json "$1"
}

# Preset files in the order renovate.json5 extends them; later rules win.
mapfile -t presets < <(
    to_json "${repo_root}/renovate.json5" |
        jq -r '.extends[] | select(startswith("github>DevSecNinja/.github//.renovate/")) | sub("^github>DevSecNinja/.github//.renovate/"; "")'
)
[ "${#presets[@]}" -gt 0 ] || fail "renovate.json5 extends no .renovate presets"

rules_json="$(
    for preset in "${presets[@]}"; do
        to_json "${renovate_dir}/${preset}" | jq --arg file "${preset}" '[(.packageRules // [])[] | . + {_file: $file}]'
    done | jq -s 'add | to_entries | map(.value + {_index: .key})'
)"

group="$(jq -c '[.[] | select(.groupSlug == "all-non-major")]' <<<"${rules_json}")"
[ "$(jq 'length' <<<"${group}")" -eq 1 ] || fail "expected exactly one rule with groupSlug all-non-major"
group_index="$(jq '.[0]._index' <<<"${group}")"

jq -e '.[0].matchUpdateTypes | index("major") | not' <<<"${group}" >/dev/null ||
    fail "the all-non-major group must never match major updates"
jq -e '.[0] | (.matchUpdateTypes | sort) == (["digest", "minor", "patch", "pin", "pinDigest"] | sort)' <<<"${group}" >/dev/null ||
    fail "the all-non-major group must match exactly the non-major update types that autoMerge.json5 automerges"
jq -e '.[0] | keys - ["description", "matchUpdateTypes", "groupName", "groupSlug", "_file", "_index"] | length == 0' \
    <<<"${group}" >/dev/null ||
    fail "the all-non-major group must not be scoped by other matchers or settings"

# Specific groups come first, so the batch rule overrides them for non-majors.
# The one exception is the jdx/mise version pin group: it must follow the
# batch rule, with an explicit groupSlug as hardening (Renovate would derive
# it from groupName anyway), so the .mise.toml min_version pin never shares a
# branch with mise [tools] updates. Renovate passes every updated dependency
# of .mise.toml to `mise lock`, which rejects jdx/mise
# (DevSecNinja/truenas-apps#985).
mise_pin_rule='.groupName == "mise" and .groupSlug == "mise"
    and .matchManagers == ["custom.regex"] and .matchDepNames == ["jdx/mise"]
    and (keys - ["description", "matchManagers", "matchDepNames", "groupName", "groupSlug", "_file", "_index"] | length == 0)'
jq -e --argjson g "${group_index}" "[.[] | select(._index > \$g and (${mise_pin_rule}))] | length == 1" \
    <<<"${rules_json}" >/dev/null ||
    fail "expected exactly one rule after the all-non-major group that moves the custom.regex jdx/mise pins to groupName and groupSlug mise, with no other matchers or settings"
late_groups="$(
    jq -r --argjson g "${group_index}" \
        ".[] | select(._index > \$g and has(\"groupName\") and .groupName != null and ((${mise_pin_rule}) | not)) | \"\(._file): \(.description // .groupName)\"" \
        <<<"${rules_json}"
)"
[ -z "${late_groups}" ] ||
    fail "rules after the all-non-major group must not set a groupName (it would split the weekly batch):
${late_groups}"

# Effective branch slugs: the jdx/mise pins get their own branch for every
# update type; mise [tools] updates stay in the weekly batch.
slug_of() {
    jq -r --argjson dep "$1" --argjson base '{}' -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules_json}" |
        jq -r '.groupSlug // "(none)"'
}
mise_dep() {
    printf '{"manager":"%s","datasource":"%s","updateType":"%s","packageName":"%s","currentValue":"%s"}' "$@"
}
for update_type in patch minor major; do
    slug="$(slug_of "$(mise_dep custom.regex github-releases "${update_type}" jdx/mise 2026.12.7)")"
    [ "${slug}" = "mise" ] || fail "jdx/mise ${update_type} pin update must use groupSlug mise, got ${slug}"
done
for tool in shellcheck node "pipx:yamllint"; do
    slug="$(slug_of "$(mise_dep mise github-releases minor "${tool}" 1.0.0)")"
    [ "${slug}" = "all-non-major" ] || fail "mise [tools] minor update of ${tool} must stay in the weekly batch, got ${slug}"
done

# The .mise.toml min_version floor soaks 30 days, so a locally installed mise
# that a package manager such as WinGet ships late still satisfies it. The
# mise version that CI installs keeps the global soak. Both share the mise
# branch.
min_version_manager="$(
    to_json "${renovate_dir}/customManagers.json5" |
        jq -c '[.customManagers[] | select(.description == "Process min_version in .mise.toml")]'
)"
jq -e 'length == 1 and .[0].depTypeTemplate == "mise-min-version"' <<<"${min_version_manager}" >/dev/null ||
    fail "the .mise.toml min_version manager must set depTypeTemplate mise-min-version, which the 30-day soak rule matches"
global_soak="$(to_json "${renovate_dir}/base.json5" | jq -c '{minimumReleaseAge}')"
effective_of() {
    jq -c --argjson dep "$1" --argjson base "${global_soak}" -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules_json}"
}
for update_type in patch minor major; do
    floor="$(effective_of "$(printf '{"manager":"custom.regex","datasource":"github-releases","depType":"mise-min-version","updateType":"%s","packageName":"jdx/mise","currentValue":"2026.11.14"}' "${update_type}")")"
    jq -e '.minimumReleaseAge == "30 days" and .groupSlug == "mise"' <<<"${floor}" >/dev/null ||
        fail "the .mise.toml min_version ${update_type} update must soak 30 days on the mise branch, got ${floor}"
    ci_pin="$(effective_of "$(mise_dep custom.regex github-releases "${update_type}" jdx/mise 2026.12.7)")"
    jq -e '.minimumReleaseAge == "14 days" and .groupSlug == "mise"' <<<"${ci_pin}" >/dev/null ||
        fail "the CI-installed jdx/mise ${update_type} update must keep the 14-day soak on the mise branch, got ${ci_pin}"
done

# Rules that need their own branch come after the group and opt out of it.
needs_own_branch="$(
    jq -c --argjson g "${group_index}" \
        '[.[] | select(has("additionalBranchPrefix") or has("schedule"))
            | {file: ._file, index: ._index, optOut: (has("groupName") and .groupName == null),
               description: (.description // "(no description)")}]' \
        <<<"${rules_json}"
)"
problems="$(
    jq -r --argjson g "${group_index}" \
        '.[] | select(.index < $g or (.optOut | not)) | "\(.file): \(.description[0:120])"' \
        <<<"${needs_own_branch}"
)"
[ -z "${problems}" ] ||
    fail "rules with their own branch prefix or schedule must come after the all-non-major group and set groupName: null:
${problems}"

jq -e --argjson g "${group_index}" \
    'any(.[]; ._index > $g and .additionalBranchPrefix == "docker-gated-" and .groupName == null and .rebaseWhen == "conflicted")' \
    <<<"${rules_json}" >/dev/null ||
    fail "the docker-gated rule must follow the group and keep groupName: null and rebaseWhen: conflicted"

base="$(to_json "${renovate_dir}/base.json5")"
jq -e '.rebaseWhen == "auto"' <<<"${base}" >/dev/null ||
    fail "base.json5 must keep Renovate's default rebaseWhen: auto (ADR 0013); only the docker-gated rule uses conflicted"
non_gated_conflicted="$(
    jq -r '.[] | select(.rebaseWhen == "conflicted" and .additionalBranchPrefix != "docker-gated-") | "\(._file): \((.description // "(no description)")[0:120])"' \
        <<<"${rules_json}"
)"
[ -z "${non_gated_conflicted}" ] ||
    fail "only the docker-gated rule may set rebaseWhen: conflicted (it breaks automerge elsewhere, ADR 0013):
${non_gated_conflicted}"

# Branch automerge pushes the branch to main directly, which a ruleset that
# requires pull requests rejects ("push declined due to repository rule
# violations"); Renovate then raises a PR anyway. Every automerge is a PR.
branch_automerge="$(
    jq -r '.[] | select(.automergeType == "branch") | "\(._file): \((.description // "(no description)")[0:120])"' \
        <<<"${rules_json}"
)"
[ -z "${branch_automerge}" ] ||
    fail "rules must not use automergeType: branch (rulesets reject the direct push to main):
${branch_automerge}"

# An automerge PR in a repository that requires up-to-date branches only
# merges once Renovate rebases it; with conflicted it never does. A docker
# automerge rule for specific images placed after the gated rule may overlap
# with it (e.g. a ghcr.io image) and would inherit its conflicted unless it
# sets rebaseWhen itself.
gated_index="$(jq '[.[] | select(.additionalBranchPrefix == "docker-gated-")][0]._index' <<<"${rules_json}")"
inherits_conflicted="$(
    jq -r --argjson gated "${gated_index}" \
        '.[] | select(._index > $gated and .automerge == true and has("matchPackageNames")
            and ((.matchDatasources // ["docker"]) | index("docker"))
            and ((.rebaseWhen // "conflicted") == "conflicted"))
          | "\(._file): \((.description // "(no description)")[0:120])"' \
        <<<"${rules_json}"
)"
[ -z "${inherits_conflicted}" ] ||
    fail "docker automerge rules after the docker-gated rule must set rebaseWhen (not conflicted) themselves:
${inherits_conflicted}"
jq -e '.schedule | length == 1' <<<"${base}" >/dev/null || fail "base.json5 must use a single weekly schedule window"
jq -e '.updateNotScheduled == true' <<<"${base}" >/dev/null ||
    fail "base.json5 must set updateNotScheduled: true so open PRs stay rebased between schedule windows"
jq -e '.lockFileMaintenance.updateNotScheduled == true' <<<"${base}" >/dev/null ||
    fail "lockFileMaintenance must keep updateNotScheduled: true so its automerge PR is not stranded"
jq -e '.lockFileMaintenance.automergeType == "pr"' <<<"${base}" >/dev/null ||
    fail "lockFileMaintenance must automerge through a PR (rulesets reject a branch automerge's direct push to main)"
jq -e '.lockFileMaintenance.schedule | length > 0' <<<"${base}" >/dev/null ||
    fail "lockFileMaintenance needs its own (monthly) schedule"
jq -e '.vulnerabilityAlerts | has("groupName") and .groupName == null and .schedule == ["at any time"]' \
    <<<"${base}" >/dev/null ||
    fail "vulnerability alerts must stay ungrouped and unscheduled"

echo "✓ Renovate batching: all-non-major group is ordered after specific groups and before every opt-out."
