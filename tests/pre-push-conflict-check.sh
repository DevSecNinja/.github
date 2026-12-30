#!/usr/bin/env bash
#
# Tests config-sync/files/scripts/pre-push-conflict-check.sh, the pre-push
# hook that config-sync distributes (config-sync/templates/README.md,
# "Pre-push conflict check"). Offline: the origin and an upstream are local
# bare repositories, `gh` is a stub, and https://github.com/ is rewritten to
# them with url.insteadOf.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="${repo_root}/config-sync/files/scripts/pre-push-conflict-check.sh"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT
cd "${tmp_dir}"

fail() {
    echo "error: $*" >&2
    exit 1
}

zero="0000000000000000000000000000000000000000"

# Isolate from the developer's git config (signing, hooks, templates).
export GIT_CONFIG_GLOBAL="${tmp_dir}/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
# The SSH cases below set their own ssh command.
unset GIT_SSH_COMMAND GIT_SSH
git config --global init.defaultBranch main
git config --global user.name "test"
git config --global user.email "test@example.com"
git config --global commit.gpgsign false
git config --global protocol.file.allow always
git config --global url."file://${tmp_dir}/github/".insteadOf "https://github.com/"

# gh stub: records its arguments and prints STUB_GH_PR (the `--jq` result of
# the pulls API: one "base URL head-repository" line per open PR) or fails for
# a branch without a PR. With STUB_GH_ONLY_UPSTREAM set, only the lookup in
# gh's default repository ({owner}/{repo}) finds it, as for a fork's PR.
mkdir -p "${tmp_dir}/bin"
cat >"${tmp_dir}/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${STUB_GH_CALLS}"
[ -n "${STUB_GH_PR:-}" ] || exit 1
case " $* " in
*" repos/{owner}/{repo}/pulls "*) ;;
*) [ -z "${STUB_GH_ONLY_UPSTREAM:-}" ] || exit 1 ;;
esac
printf '%s\n' "${STUB_GH_PR}"
EOF
chmod +x "${tmp_dir}/bin/gh"
export PATH="${tmp_dir}/bin:${PATH}"
export STUB_GH_PR="" STUB_GH_ONLY_UPSTREAM="" STUB_GH_CALLS="${tmp_dir}/gh-calls"

origin="${tmp_dir}/github/DevSecNinja/demo"
upstream="${tmp_dir}/github/Upstream/demo"
git init --quiet --bare "${origin}"
git init --quiet --bare "${upstream}"

commit_file() {
    local dir="$1" file="$2" content="$3"
    echo "${content}" >"${dir}/${file}"
    git -C "${dir}" add "${file}"
    git -C "${dir}" commit --quiet -m "${file}: ${content}"
}

work="${tmp_dir}/work"
git clone --quiet "${origin}" "${work}" 2>/dev/null
commit_file "${work}" f "base"
git -C "${work}" push --quiet origin HEAD:refs/heads/main
git -C "${work}" push --quiet "${upstream}" HEAD:refs/heads/main

# A second clone moves the bases on, as another merged PR would.
other="${tmp_dir}/other"
git clone --quiet "${origin}" "${other}" 2>/dev/null

branch() {
    local name="$1" file="$2" content="$3"
    git -C "${work}" checkout --quiet -b "${name}" main
    commit_file "${work}" "${file}" "${content}"
    git -C "${work}" checkout --quiet main
}

# Runs the hook from ${work} with main checked out, so it must check the
# pushed sha rather than HEAD. Sets ${status} and ${output} (stderr).
run_hook() {
    local input="$1"
    status=0
    output="$(cd "${work}" && printf '%s\n' "${input}" |
        bash "${script}" origin "${origin}" 2>&1 >/dev/null)" || status=$?
}

push_line() {
    local name="$1" sha
    sha="$(git -C "${work}" rev-parse "${name}")"
    echo "refs/heads/${name} ${sha} refs/heads/${name} ${zero}"
}

expect() {
    local case_name="$1" want="$2"
    [ "${status}" -eq "${want}" ] ||
        fail "${case_name}: exit status ${status}, want ${want}; output:
${output}"
}

branch feature f "feature"
branch clean g "clean"

# Clean: the branch adds a file main doesn't touch.
STUB_GH_PR="main https://github.com/DevSecNinja/demo/pull/1 DevSecNinja/demo"
run_hook "$(push_line clean)"
expect "clean" 0
[ -z "${output}" ] || fail "clean: unexpected output: ${output}"

# Behind but clean: main moves on elsewhere; that alone must not block.
git -C "${other}" pull --quiet origin main
commit_file "${other}" h "elsewhere"
git -C "${other}" push --quiet origin HEAD:refs/heads/main
run_hook "$(push_line clean)"
expect "behind but clean" 0

# Conflict: main changes the file the branch changes.
commit_file "${other}" f "main"
git -C "${other}" push --quiet origin HEAD:refs/heads/main
STUB_GH_PR="main https://github.com/DevSecNinja/demo/pull/2 DevSecNinja/demo"
run_hook "$(push_line feature)"
expect "conflict" 1
grep -Fxq "  f" <<<"${output}" || fail "conflict: f is not listed: ${output}"
grep -Fq "feature conflicts with main" <<<"${output}" || fail "conflict: unclear message: ${output}"

# Several refs in one push: one conflict blocks the push.
run_hook "$(push_line clean)
$(push_line feature)"
expect "two refs" 1

# Tag push: never checked, even on a conflicting commit.
feature_sha="$(git -C "${work}" rev-parse feature)"
run_hook "refs/tags/v1 ${feature_sha} refs/tags/v1 ${zero}"
expect "tag" 0

# Deletion: an all-zero local sha.
run_hook "(delete) ${zero} refs/heads/feature ${feature_sha}"
expect "deletion" 0

# Missing base: the PR's base branch doesn't exist; warn and continue.
STUB_GH_PR="gone https://github.com/DevSecNinja/demo/pull/3 DevSecNinja/demo"
run_hook "$(push_line feature)"
expect "missing base" 0
grep -Fq "warning: can't fetch gone" <<<"${output}" || fail "missing base: no warning: ${output}"

# Unknown branch: no PR, so the default branch of origin is the base.
STUB_GH_PR=""
run_hook "$(push_line feature)"
expect "default-branch fallback" 1

# The PR lookup asks the pulls API for the pushed owner's head branch, in the
# pushed repository first and then in gh's default repository (a fork's
# upstream). The head filter is exact, so no page limit can hide the PR.
rm -f "${STUB_GH_CALLS}"
STUB_GH_PR="main https://github.com/DevSecNinja/demo/pull/1 DevSecNinja/demo"
run_hook "$(push_line feature)"
grep -Fq "api -X GET repos/DevSecNinja/demo/pulls -f head=DevSecNinja:feature -f state=open " <<<"$(head -1 "${STUB_GH_CALLS}")" ||
    fail "PR lookup not scoped to the pushed repository and owner: $(cat "${STUB_GH_CALLS}")"

# A numeric branch name is a branch, not PR #123: never `gh pr view 123`.
git -C "${work}" branch 123 feature
rm -f "${STUB_GH_CALLS}"
STUB_GH_PR=""
run_hook "$(push_line 123)"
grep -Fq -- "-f head=DevSecNinja:123 " "${STUB_GH_CALLS}" ||
    fail "numeric branch: not looked up by head branch: $(cat "${STUB_GH_CALLS}")"
! grep -q "^pr view" "${STUB_GH_CALLS}" || fail "numeric branch: gh pr view can open PR #123: $(cat "${STUB_GH_CALLS}")"

# Another repository's PR for a branch of the same name (origin's, while
# pushing to a second remote) is ignored, also when listed before the pushed
# repository's own PR: its base `clean` is not this repository's, so using it
# would miss the conflict with main.
STUB_GH_PR="clean https://github.com/DevSecNinja/other/pull/8 DevSecNinja/other"
run_hook "$(push_line feature)"
expect "other repository's PR" 1
grep -Fq "feature conflicts with main" <<<"${output}" || fail "other repository's PR: wrong base: ${output}"
STUB_GH_PR="clean https://github.com/DevSecNinja/other/pull/8 DevSecNinja/other
gone https://github.com/DevSecNinja/demo/pull/11 DevSecNinja/demo"
run_hook "$(push_line feature)"
grep -Fq "warning: can't fetch gone" <<<"${output}" ||
    fail "two listed PRs: the pushed repository's PR (base gone) is not used: ${output}"

# Stacked PR: the base is the branch below, not main. The branch below moves
# on with a change that conflicts with the stacked branch.
git -C "${work}" checkout --quiet -b stacked clean
commit_file "${work}" g "stacked"
git -C "${work}" checkout --quiet clean
commit_file "${work}" g "clean v2"
git -C "${work}" push --quiet origin clean:refs/heads/clean
git -C "${work}" checkout --quiet main
STUB_GH_PR="main https://github.com/DevSecNinja/demo/pull/4 DevSecNinja/demo"
run_hook "$(push_line stacked)"
expect "stacked against main" 0
STUB_GH_PR="clean https://github.com/DevSecNinja/demo/pull/5 DevSecNinja/demo"
run_hook "$(push_line stacked)"
expect "stacked against the branch below" 1

# Fork PR: the base lives upstream, which conflicts while origin's main doesn't.
git -C "${work}" checkout --quiet -b upstream-change "$(git -C "${work}" rev-list --max-parents=0 main)"
commit_file "${work}" g "upstream"
git -C "${work}" push --quiet "${upstream}" HEAD:refs/heads/main
git -C "${work}" checkout --quiet main
STUB_GH_PR="main https://github.com/Upstream/demo/pull/6 DevSecNinja/demo"
run_hook "$(push_line clean)"
expect "fork PR" 1
grep -Fq "https://github.com/Upstream/demo" <<<"${output}" || fail "fork PR: wrong base repository: ${output}"

# A fork PR that only gh's default repository knows (the `--repo` lookup in
# the fork finds nothing): the fallback lookup finds it, and its upstream
# base, which conflicts, is used rather than the fork's clean default branch.
STUB_GH_PR=""
run_hook "$(push_line clean)"
expect "fork default branch" 0
rm -f "${STUB_GH_CALLS}"
STUB_GH_ONLY_UPSTREAM=1 STUB_GH_PR="main https://github.com/Upstream/demo/pull/10 DevSecNinja/demo" \
    run_hook "$(push_line clean)"
expect "fork PR found upstream" 1
grep -Fq "https://github.com/Upstream/demo" <<<"${output}" ||
    fail "fork PR found upstream: wrong base repository: ${output}"
grep -Fq "api -X GET repos/{owner}/{repo}/pulls -f head=DevSecNinja:clean " <<<"$(sed -n 2p "${STUB_GH_CALLS}")" ||
    fail "no lookup in gh's default repository: $(cat "${STUB_GH_CALLS}")"

# A remote whose pushurl differs from its fetch URL: the base is read from the
# URL being pushed to (origin, where `clean` is clean), not from the remote's
# fetch URL (upstream, whose main conflicts with `clean`).
git -C "${work}" remote add split "${upstream}"
git -C "${work}" remote set-url --push split "${origin}"
STUB_GH_PR=""
status=0
output="$(cd "${work}" && push_line clean | bash "${script}" split "${origin}" 2>&1 >/dev/null)" || status=$?
expect "pushurl differs from the fetch URL" 0
[ -z "${output}" ] || fail "pushurl differs from the fetch URL: unexpected output: ${output}"
git -C "${work}" remote remove split

# SSH never prompts: the hook runs the configured ssh command (or
# core.sshCommand) with BatchMode=yes. A fake ssh records its arguments and
# fails, so the hook warns and the push goes on.
cat >"${tmp_dir}/bin/fake-ssh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FAKE_SSH_LOG}"
exit 255
EOF
chmod +x "${tmp_dir}/bin/fake-ssh"
export FAKE_SSH_LOG="${tmp_dir}/ssh-log"
ssh_hook() {
    status=0
    output="$(cd "${work}" && push_line clean |
        bash "${script}" sshremote "ssh://git@example.invalid/DevSecNinja/demo.git" 2>&1 >/dev/null)" || status=$?
}
git -C "${work}" remote add sshremote "ssh://git@example.invalid/DevSecNinja/demo.git"
STUB_GH_PR=""
rm -f "${FAKE_SSH_LOG}"
GIT_SSH_COMMAND="fake-ssh -i key" ssh_hook
expect "ssh with GIT_SSH_COMMAND" 0
grep -q "^-i key -o BatchMode=yes " "${FAKE_SSH_LOG}" ||
    fail "ssh with GIT_SSH_COMMAND: not run in batch mode: $(cat "${FAKE_SSH_LOG}" 2>&1)"
rm -f "${FAKE_SSH_LOG}"
git -C "${work}" config core.sshCommand "fake-ssh -i other"
ssh_hook
expect "ssh with core.sshCommand" 0
grep -q "^-i other -o BatchMode=yes " "${FAKE_SSH_LOG}" ||
    fail "ssh with core.sshCommand: not kept, or not in batch mode: $(cat "${FAKE_SSH_LOG}" 2>&1)"
git -C "${work}" config --unset core.sshCommand
git -C "${work}" remote remove sshremote

# Fork PR from the fork's main into upstream's main: same name, other
# repository, so it is still checked.
git -C "${work}" checkout --quiet -b fork-main clean
git -C "${work}" checkout --quiet main
STUB_GH_PR="main https://github.com/Upstream/demo/pull/7 DevSecNinja/demo"
run_hook "refs/heads/fork-main $(git -C "${work}" rev-parse fork-main) refs/heads/main ${zero}"
expect "fork PR from main" 1
grep -Fq "git switch fork-main" <<<"${output}" || fail "fork PR from main: no switch hint for the pushed branch: ${output}"

# One push that updates both a branch and its base: the branch is checked
# against the pushed base, not the old one on the remote.
git -C "${work}" fetch --quiet origin main
git -C "${work}" checkout --quiet -b same-push FETCH_HEAD
commit_file "${work}" sp "branch"
git -C "${work}" checkout --quiet -b new-main FETCH_HEAD
commit_file "${work}" sp "main"
git -C "${work}" checkout --quiet main
STUB_GH_PR="main https://github.com/DevSecNinja/demo/pull/9 DevSecNinja/demo"
run_hook "$(push_line same-push)"
expect "base unchanged on the remote" 0
run_hook "refs/heads/new-main $(git -C "${work}" rev-parse new-main) refs/heads/main ${zero}
$(push_line same-push)"
expect "base in the same push" 1
grep -Fxq "  sp" <<<"${output}" || fail "base in the same push: sp is not listed: ${output}"
# The remote still has the old base, so the hint merges the pushed one.
grep -Fxq "  git merge $(git -C "${work}" rev-parse new-main)" <<<"${output}" ||
    fail "base in the same push: the hint doesn't merge the pushed base: ${output}"

# A default branch whose name contains the remote's name (origin/release):
# the ls-remote answer is used as it is, not stripped to `release`.
release="${tmp_dir}/github/DevSecNinja/release"
git init --quiet --bare "${release}"
git -C "${release}" symbolic-ref HEAD refs/heads/origin/release
release_work="${tmp_dir}/release-work"
git clone --quiet "${release}" "${release_work}" 2>/dev/null
commit_file "${release_work}" r "base"
git -C "${release_work}" push --quiet origin HEAD:refs/heads/origin/release
git -C "${release_work}" checkout --quiet -b rel-feature
commit_file "${release_work}" r "feature"
git -C "${release_work}" checkout --quiet -
commit_file "${release_work}" r "release"
git -C "${release_work}" push --quiet origin HEAD:refs/heads/origin/release
STUB_GH_PR=""
status=0
output="$(cd "${release_work}" &&
    echo "refs/heads/rel-feature $(git rev-parse rel-feature) refs/heads/rel-feature ${zero}" |
    bash "${script}" origin "${release}" 2>&1 >/dev/null)" || status=$?
expect "default branch origin/release" 1
grep -Fq "rel-feature conflicts with origin/release" <<<"${output}" ||
    fail "default branch origin/release: wrong base: ${output}"

# Every run deletes its base ref.
leftover="$(git -C "${work}" for-each-ref refs/pre-push/)"
[ -z "${leftover}" ] || fail "base refs were left behind: ${leftover}"

echo "pre-push-conflict-check tests passed"
