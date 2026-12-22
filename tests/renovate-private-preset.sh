#!/usr/bin/env bash
#
# Contract test for the private-repository preset (ADR 0019).
#
# .renovate/private.json5 is extended last by private repositories, which pay
# for Actions minutes and cannot require up-to-date branches. It may only set
# the options below. In particular it must never set a top-level
# updateNotScheduled: false: Renovate merges automerge PRs itself in those
# repositories, and with false it skips a branch, merge included, outside the
# weekly window (tests/renovate-update-not-scheduled.sh checks the resolved
# top-level value of a repository that extends the preset).

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
renovate_dir="${repo_root}/.renovate"
preset_ref="github>DevSecNinja/.github//.renovate/private.json5"

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v pyjson5 >/dev/null 2>&1 || fail "'pyjson5' not found on PATH. Run via 'mise run test'."

to_json() {
    pyjson5 --as-json "$1" | tr -d '\r'
}

private="$(to_json "${renovate_dir}/private.json5")"
base="$(to_json "${renovate_dir}/base.json5")"

jq -e '(keys - ["$schema", "description", "rebaseWhen", "major", "vulnerabilityAlerts"]) | length == 0' <<<"${private}" >/dev/null ||
    fail "private.json5 may only set rebaseWhen, major and vulnerabilityAlerts; anything else belongs in the shared presets: $(jq -c 'keys' <<<"${private}")"

jq -e '.rebaseWhen == "conflicted"' <<<"${private}" >/dev/null ||
    fail "private.json5 must set rebaseWhen: conflicted (private repositories cannot require up-to-date branches)"
jq -e '.major | .dependencyDashboardApproval == true and .updateNotScheduled == false' <<<"${private}" >/dev/null ||
    fail "private.json5 must hold majors for Dependency Dashboard approval and update open major PRs only in the schedule window"
jq -e '.major | keys - ["dependencyDashboardApproval", "updateNotScheduled"] | length == 0' <<<"${private}" >/dev/null ||
    fail "private.json5 major must only set dependencyDashboardApproval and updateNotScheduled"

# Security fixes: never wait for approval, and keep base.json5's immediate,
# ungrouped settings (the preset must not override them).
jq -e '.vulnerabilityAlerts | .dependencyDashboardApproval == false and (keys == ["dependencyDashboardApproval"])' <<<"${private}" >/dev/null ||
    fail "private.json5 vulnerabilityAlerts must only set dependencyDashboardApproval: false"
jq -e '.vulnerabilityAlerts | .schedule == ["at any time"] and .groupName == null' <<<"${base}" >/dev/null ||
    fail "base.json5 vulnerabilityAlerts must stay immediate and ungrouped; private.json5 relies on it"

# What the preset leaves to base.json5.
jq -e '.updateNotScheduled == true and .lockFileMaintenance.updateNotScheduled == true' <<<"${base}" >/dev/null ||
    fail "base.json5 must keep updateNotScheduled: true, also for lockFileMaintenance, so automerge is not stranded outside the window"

# The documented opt-in entry must name the real preset.
for doc in docs/architecture.md config-sync/templates/README.md docs/design-decisions/0019-private-repo-renovate-preset.md; do
    grep -Fq "\"${preset_ref}\"" "${repo_root}/${doc}" || fail "${doc} must show the opt-in entry \"${preset_ref}\""
done

echo "✓ Renovate private preset: conflict-only rebases, majors need approval, no top-level updateNotScheduled: false."
