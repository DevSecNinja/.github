#!/usr/bin/env bash
#
# Runs apm install to refresh apm.lock.yaml and redeploy the primitives (job
# materialize of .github/workflows/apm-materialize.yml).
#
# APM keeps the baseline that lets it update deployed skill files in a
# per-user receipt (~/.apm/deployment-receipts), which a fresh runner never
# has. Without it, apm 0.35.0 removes a skill's files as stale and then refuses
# to redeploy them, so the materialize PR deleted every installed skill
# (DevSecNinja/.github#713); later versions fail the install instead. Removing
# the skill files the lock file records first makes apm redeploy them from the
# pinned source: an unchanged skill comes back byte for byte, a changed one
# shows up in the materialize PR's diff.

set -euo pipefail

root="$(pwd -P)"

# Prints the deployed_files of every skill dependency in apm.lock.yaml.
skill_files() {
    awk '
        function flush(   i) {
            if (type == "claude_skill")
                for (i = 1; i <= n; i++) print files[i]
            type = ""; n = 0; in_files = 0
        }
        /^[^[:space:]-]/ { flush(); in_deps = ($0 ~ /^dependencies:/); next }
        !in_deps { next }
        /^- / { flush() }
        {
            line = $0
            sub(/^- /, "  ", line)
            if (line ~ /^  package_type: /) { type = substr(line, 17) }
            if (line ~ /^  [a-z_]+:/) { in_files = (line ~ /^  deployed_files:/); next }
            if (in_files && line ~ /^  - /) { files[++n] = substr(line, 5) }
        }
        END { flush() }
    ' apm.lock.yaml
}

# True when $1 resolves to a path inside the checkout (symlinked parents
# included), so nothing outside it is ever removed.
inside_checkout() {
    local resolved
    resolved="$(realpath -m -- "$1")" || return 1
    [[ "${resolved}" == "${root}/"* ]]
}

if [ -f apm.lock.yaml ]; then
    mapfile -t paths < <(skill_files)
    # Only the regular files apm recorded: files apm didn't deploy stay, and
    # symlinks are never followed.
    for path in "${paths[@]}"; do
        if [ -f "${path}" ] && [ ! -L "${path}" ] && inside_checkout "${path}"; then
            rm -f -- "${path}"
            echo "removed for redeploy: ${path}"
        fi
    done
    # Then the empty directories left inside the recorded ones.
    for path in "${paths[@]}"; do
        if [ -d "${path}" ] && [ ! -L "${path}" ] && inside_checkout "${path}"; then
            find "${path}" -depth -type d -empty -delete
        fi
    done
fi

apm --version
apm install
