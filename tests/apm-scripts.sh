#!/usr/bin/env bash
#
# Tests the scripts that .github/workflows/apm-sync.yml (scripts/apm-sync/) and
# .github/workflows/apm-materialize.yml (scripts/apm-materialize/) run (#537),
# with stand-ins for curl, python3 and apm.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

# Stand-ins that log their arguments to ${calls}.
bin="${tmp_dir}/bin"
calls="${tmp_dir}/calls"
mkdir -p "${bin}"
cat >"${bin}/apm" <<'EOF'
#!/usr/bin/env bash
# `apm install --help` isn't logged; it offers --no-frozen when APM_NO_FROZEN
# is set, like apm 0.38.
if [ "$1" = install ] && [ "${2:-}" = --help ]; then
    [ -z "${APM_NO_FROZEN:-}" ] || echo "  --frozen / --no-frozen"
    exit 0
fi
echo "apm $*" >>"${CALLS}"
# APM_REDEPLOY: files "apm install" writes back, executable as apm does.
if [ "$1" = install ] && [ -n "${APM_REDEPLOY:-}" ]; then
    for file in ${APM_REDEPLOY}; do
        mkdir -p "$(dirname "${file}")"
        touch "${file}"
        chmod 755 "${file}"
    done
fi
[ "${APM_FAIL:-}" != "$1" ]
EOF
cat >"${bin}/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >>"${CALLS}"
[ -z "${CURL_FAIL:-}" ] || exit 22
echo 'echo "installer VERSION=${VERSION} APM_INSTALL_DIR=${APM_INSTALL_DIR} APM_LIB_DIR=${APM_LIB_DIR}" >>"${CALLS}"'
EOF
cat >"${bin}/python3" <<'EOF'
#!/usr/bin/env bash
echo "python3 $*" >>"${CALLS}"
EOF
# GIT_LS_REMOTE: what `git ls-remote` prints (nothing by default).
cat >"${bin}/git" <<'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
    if [ "${arg}" = ls-remote ]; then
        printf '%s' "${GIT_LS_REMOTE:-}"
        exit 0
    fi
done
exit 1
EOF
chmod +x "${bin}"/*

# Runs scripts/$1 in a fresh scratch directory (with apm.yml when $2 is "yes"),
# with the stand-ins first on PATH and env from the remaining arguments.
run() {
    local script="${repo_root}/scripts/$1"
    local manifest="$2"
    shift 2
    rm -rf "${tmp_dir}/repo" "${calls}" "${tmp_dir}/output" "${tmp_dir}/path"
    mkdir -p "${tmp_dir}/repo"
    touch "${calls}" "${tmp_dir}/output" "${tmp_dir}/path"
    [ "${manifest}" != yes ] || echo "dependencies: {}" >"${tmp_dir}/repo/apm.yml"
    (
        cd "${tmp_dir}/repo"
        env PATH="${bin}:${PATH}" CALLS="${calls}" HOME="${tmp_dir}/home" \
            GITHUB_OUTPUT="${tmp_dir}/output" GITHUB_PATH="${tmp_dir}/path" "$@" \
            bash "${script}" >"${tmp_dir}/log" 2>&1
    )
}

expect_calls() {
    [ "$(cat "${calls}")" = "$1" ] || fail "unexpected calls:"$'\n'"$(cat "${calls}")"$'\n'"expected:"$'\n'"$1"
}

# check-manifest.sh: skip without apm.yml, in both workflows.
for kind in sync materialize; do
    run "apm-${kind}/check-manifest.sh" no || fail "apm-${kind}: a repo without apm.yml must not fail"
    grep -Fxq "skip=true" "${tmp_dir}/output" || fail "apm-${kind}: no apm.yml must set skip=true"
    grep -Fxq "::notice::No apm.yml in this repo; nothing to ${kind}." "${tmp_dir}/log" ||
        fail "apm-${kind}: no apm.yml must explain the skip"
    run "apm-${kind}/check-manifest.sh" yes || fail "apm-${kind}: a repo with apm.yml must not fail"
    [ "$(cat "${tmp_dir}/output")" = "skip=false" ] || fail "apm-${kind}: apm.yml must set skip=false"
done

# apm-sync/install-apm.sh: pipes the official installer to sh with the step env.
run apm-sync/install-apm.sh yes VERSION=1.2.3 APM_INSTALL_DIR=/opt/apm/bin APM_LIB_DIR=/opt/apm/lib ||
    fail "apm-sync: install-apm.sh failed: $(cat "${tmp_dir}/log")"
expect_calls "curl -sSL https://aka.ms/apm-unix
installer VERSION=1.2.3 APM_INSTALL_DIR=/opt/apm/bin APM_LIB_DIR=/opt/apm/lib"
[ "$(cat "${tmp_dir}/path")" = /opt/apm/bin ] || fail "apm-sync: the install dir must be added to GITHUB_PATH"
if run apm-sync/install-apm.sh yes CURL_FAIL=1 APM_INSTALL_DIR=/opt/apm/bin; then
    fail "apm-sync: a failed installer download must fail the step"
fi
[ ! -s "${tmp_dir}/path" ] || fail "apm-sync: a failed install must not touch GITHUB_PATH"

# apm-sync/update.sh: PACKAGES is split into arguments; empty updates all.
run apm-sync/update.sh yes PACKAGES="owner/a  owner/b" || fail "apm-sync: update.sh failed: $(cat "${tmp_dir}/log")"
expect_calls $'apm --version\napm update --yes owner/a owner/b'
run apm-sync/update.sh yes PACKAGES="" || fail "apm-sync: update.sh without packages failed"
expect_calls $'apm --version\napm update --yes'
if run apm-sync/update.sh yes PACKAGES="" APM_FAIL=update; then
    fail "apm-sync: a failed apm update must fail the step"
fi

# apm-materialize/install-apm.sh: pins apm-cli and adds the user bin dir.
run apm-materialize/install-apm.sh yes apm_cli_version=0.35.0 ||
    fail "apm-materialize: install-apm.sh failed: $(cat "${tmp_dir}/log")"
expect_calls "python3 -m pip install --user apm-cli==0.35.0"
[ "$(cat "${tmp_dir}/path")" = "${tmp_dir}/home/.local/bin" ] ||
    fail "apm-materialize: ~/.local/bin must be added to GITHUB_PATH"

# apm-materialize/install.sh: logs the version, then installs, with
# --no-frozen when apm offers it (apm 0.38 is frozen by default under CI).
run apm-materialize/install.sh yes || fail "apm-materialize: install.sh failed: $(cat "${tmp_dir}/log")"
expect_calls $'apm --version\napm install'
run apm-materialize/install.sh yes APM_NO_FROZEN=1 ||
    fail "apm-materialize: install.sh with --no-frozen failed: $(cat "${tmp_dir}/log")"
expect_calls $'apm --version\napm install --no-frozen'
if run apm-materialize/install.sh yes APM_FAIL=install; then
    fail "apm-materialize: a failed apm install must fail the step"
fi

# apm-materialize/install.sh: removes the files of skill dependencies recorded
# in apm.lock.yaml before apm install, so apm redeploys them without the
# per-user deployment receipt a fresh runner lacks (#713). Other dependencies'
# files, files apm didn't record, paths outside the checkout (also through a
# symlinked parent) and unsafe paths stay.
rm -rf "${tmp_dir}/repo" "${calls}" "${tmp_dir}/external"
mkdir -p "${tmp_dir}/repo/.agents/skills/a-skill/scripts" "${tmp_dir}/repo/.agents/skills/b-skill" \
    "${tmp_dir}/repo/.agents/skills/d-skill" "${tmp_dir}/repo/.agents/skills/e-skill" \
    "${tmp_dir}/repo/.github/instructions" "${tmp_dir}/external/c-skill"
touch "${calls}" "${tmp_dir}/repo/.agents/skills/a-skill/SKILL.md" \
    "${tmp_dir}/repo/.agents/skills/a-skill/scripts/run.py" \
    "${tmp_dir}/repo/.agents/skills/b-skill/SKILL.md" "${tmp_dir}/repo/.agents/skills/b-skill/NOTES.md" \
    "${tmp_dir}/repo/.agents/skills/d-skill/SKILL.md" \
    "${tmp_dir}/repo/.agents/skills/e-skill/a #1.md" "${tmp_dir}/repo/.agents/skills/e-skill/b #2.md" \
    "${tmp_dir}/repo/.agents/skills/e-skill/caf\\u00e9.md" \
    "${tmp_dir}/repo/.github/instructions/a.instructions.md" "${tmp_dir}/outside" \
    "${tmp_dir}/external/c-skill/SKILL.md"
ln -s "${tmp_dir}/external" "${tmp_dir}/repo/.agents/linked"
ln -s skills/d-skill "${tmp_dir}/repo/.agents/alias"
echo "dependencies: {}" >"${tmp_dir}/repo/apm.yml"
cat >"${tmp_dir}/repo/apm.lock.yaml" <<'EOF'
lockfile_version: '1'
dependencies:
- repo_url: owner/toolkit
  name: toolkit-instruction
  package_type: apm_package
  deployed_files:
  - .github/instructions/a.instructions.md
  deployed_file_hashes:
    .github/instructions/a.instructions.md: sha256:0
- repo_url: owner/toolkit
  name: toolkit-skill
  package_type: claude_skill
  deployed_files:
  - .agents/skills/a-skill
  - .agents/skills/a-skill/SKILL.md
  - .agents/skills/a-skill/scripts/run.py
  - ../outside
  deployed_file_hashes:
    .agents/skills/a-skill/SKILL.md: sha256:0
- repo_url: owner/toolkit
  name: toolkit-skill-b
  package_type: claude_skill
  deployed_files:
  - .agents/skills/b-skill
  - .agents/skills/b-skill/SKILL.md
- repo_url: owner/toolkit
  name: toolkit-skill-c
  package_type: claude_skill
  deployed_files:
  - .agents/linked/c-skill
  - .agents/linked/c-skill/SKILL.md
- repo_url: owner/toolkit
  name: toolkit-skill-d
  package_type: claude_skill
  deployed_files:
  - .agents/alias/SKILL.md
- repo_url: owner/toolkit
  name: toolkit-skill-e
  package_type: claude_skill
  deployed_files:
  - '.agents/skills/e-skill/a #1.md'
  - ".agents/skills/e-skill/b #2.md"
  - ".agents/skills/e-skill/caf\u00e9.md"
deployments:
- kind: project-relative
  value: .github/instructions/a.instructions.md
EOF
(
    cd "${tmp_dir}/repo"
    env PATH="${bin}:${PATH}" CALLS="${calls}" HOME="${tmp_dir}/home" \
        bash "${repo_root}/scripts/apm-materialize/install.sh" >"${tmp_dir}/log" 2>&1
) || fail "apm-materialize: install.sh with a skill in the lock failed: $(cat "${tmp_dir}/log")"
expect_calls $'apm --version\napm install'
[ ! -e "${tmp_dir}/repo/.agents/skills/a-skill" ] ||
    fail "apm-materialize: a locked skill must be removed before apm install redeploys it"
[ ! -e "${tmp_dir}/repo/.agents/skills/b-skill/SKILL.md" ] ||
    fail "apm-materialize: a locked skill file must be removed before apm install redeploys it"
[ -f "${tmp_dir}/repo/.agents/skills/b-skill/NOTES.md" ] ||
    fail "apm-materialize: a file apm didn't record must stay"
[ -f "${tmp_dir}/repo/.github/instructions/a.instructions.md" ] ||
    fail "apm-materialize: files of non-skill dependencies must stay"
[ -f "${tmp_dir}/outside" ] || fail "apm-materialize: a lock path outside the repo must not be removed"
[ -f "${tmp_dir}/external/c-skill/SKILL.md" ] ||
    fail "apm-materialize: a path behind a symlinked parent must not be removed"
[ -f "${tmp_dir}/repo/.agents/skills/d-skill/SKILL.md" ] ||
    fail "apm-materialize: a path behind a symlink inside the checkout must not be removed"
[ ! -e "${tmp_dir}/repo/.agents/skills/e-skill/a #1.md" ] && [ ! -e "${tmp_dir}/repo/.agents/skills/e-skill/b #2.md" ] ||
    fail "apm-materialize: quoted lock paths must be decoded and removed"
[ -f "${tmp_dir}/repo/.agents/skills/e-skill/caf\\u00e9.md" ] ||
    fail "apm-materialize: a path with an unsupported YAML escape must be skipped, not taken literally"
rm -rf "${tmp_dir}/outside" "${tmp_dir}/external"

# apm-materialize/install.sh: a redeployed file gets its old mode back (apm
# writes skill scripts as 755), so the materialize PR has no mode-only change.
rm -rf "${tmp_dir}/repo" "${calls}"
mkdir -p "${tmp_dir}/repo/.agents/skills/f-skill"
touch "${calls}" "${tmp_dir}/repo/.agents/skills/f-skill/tool.py" "${tmp_dir}/repo/.agents/skills/f-skill/run.sh"
chmod 644 "${tmp_dir}/repo/.agents/skills/f-skill/tool.py"
chmod 755 "${tmp_dir}/repo/.agents/skills/f-skill/run.sh"
echo "dependencies: {}" >"${tmp_dir}/repo/apm.yml"
cat >"${tmp_dir}/repo/apm.lock.yaml" <<'EOF'
lockfile_version: '1'
dependencies:
- repo_url: owner/toolkit
  name: toolkit-skill-f
  package_type: claude_skill
  deployed_files:
  - .agents/skills/f-skill
  - .agents/skills/f-skill/tool.py
  - .agents/skills/f-skill/run.sh
EOF
(
    cd "${tmp_dir}/repo"
    env PATH="${bin}:${PATH}" CALLS="${calls}" HOME="${tmp_dir}/home" \
        APM_REDEPLOY=".agents/skills/f-skill/tool.py .agents/skills/f-skill/run.sh" \
        bash "${repo_root}/scripts/apm-materialize/install.sh" >"${tmp_dir}/log" 2>&1
) || fail "apm-materialize: install.sh with a redeployed skill failed: $(cat "${tmp_dir}/log")"
[ -f "${tmp_dir}/repo/.agents/skills/f-skill/tool.py" ] && [ ! -x "${tmp_dir}/repo/.agents/skills/f-skill/tool.py" ] ||
    fail "apm-materialize: a redeployed file that wasn't executable must not become executable"
[ -x "${tmp_dir}/repo/.agents/skills/f-skill/run.sh" ] ||
    fail "apm-materialize: a redeployed executable file must stay executable"

# apm-materialize/install.sh: a dependency apm left with a resolved_ref but no
# resolved_commit (a rate-limited commits API) gets its commit from git
# ls-remote, preferring a peeled annotated tag; without one the step fails.
lock_with() {
    rm -rf "${tmp_dir}/repo" "${calls}"
    mkdir -p "${tmp_dir}/repo"
    touch "${calls}"
    echo "dependencies: {}" >"${tmp_dir}/repo/apm.yml"
    printf '%s\n' "lockfile_version: '1'" "dependencies:" "- repo_url: owner/toolkit" \
        "  name: toolkit-instruction" "  host: github.com" "$@" "  version: 1.0.0" >"${tmp_dir}/repo/apm.lock.yaml"
}
install_in_repo() {
    (
        cd "${tmp_dir}/repo"
        env PATH="${bin}:${PATH}" CALLS="${calls}" HOME="${tmp_dir}/home" "$@" \
            bash "${repo_root}/scripts/apm-materialize/install.sh" >"${tmp_dir}/log" 2>&1
    )
}
tag_sha=1111111111111111111111111111111111111111
peeled_sha=2222222222222222222222222222222222222222
lock_with "  resolved_ref: v1.2.3"
install_in_repo GIT_LS_REMOTE="${tag_sha}"$'\trefs/tags/v1.2.3\n'"${peeled_sha}"$'\trefs/tags/v1.2.3^{}\n' ||
    fail "apm-materialize: a ref git ls-remote resolves must pass: $(cat "${tmp_dir}/log")"
grep -Fxq "  resolved_commit: ${peeled_sha}" "${tmp_dir}/repo/apm.lock.yaml" ||
    fail "apm-materialize: the peeled tag commit must be written to the lock: $(cat "${tmp_dir}/repo/apm.lock.yaml")"
[ "$(grep -A1 "resolved_commit" "${tmp_dir}/repo/apm.lock.yaml" | tail -n1)" = "  resolved_ref: v1.2.3" ] ||
    fail "apm-materialize: resolved_commit must be written right before resolved_ref"
lock_with "  resolved_ref: '1.0'"
install_in_repo GIT_LS_REMOTE="${tag_sha}"$'\trefs/tags/1.0\n' ||
    fail "apm-materialize: a quoted numeric ref must be unquoted before git ls-remote: $(cat "${tmp_dir}/log")"
grep -Fxq "  resolved_commit: ${tag_sha}" "${tmp_dir}/repo/apm.lock.yaml" ||
    fail "apm-materialize: the tag commit of a quoted ref must be written to the lock"
lock_with "  resolved_ref: v1.2.3"
if install_in_repo GIT_LS_REMOTE=""; then
    fail "apm-materialize: a dependency without resolved_commit must fail the step"
fi
grep -Fq "1 github.com owner/toolkit v1.2.3" "${tmp_dir}/log" ||
    fail "apm-materialize: the unpinned dependency must be named: $(cat "${tmp_dir}/log")"
lock_with "  resolved_commit: 0123456789abcdef0123456789abcdef01234567" "  resolved_ref: v1.2.3"
install_in_repo || fail "apm-materialize: a pinned dependency must pass: $(cat "${tmp_dir}/log")"

echo "✓ apm-sync and apm-materialize scripts behave as before."
