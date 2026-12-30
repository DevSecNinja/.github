#!/usr/bin/env bash
#
# Pre-push hook: blocks a push when a pushed branch conflicts with its PR's
# base, before the push starts a CI run. Synced by config-sync from
# DevSecNinja/.github; the convention is documented in
# config-sync/templates/README.md#pre-push-conflict-check there.
#
# lefthook runs it with `use_stdin = true`:
#   run = "bash scripts/pre-push-conflict-check.sh {1} {2}"
# Args: the remote name and URL, as Git passes them to pre-push.
# Stdin: one `<local ref> <local sha> <remote ref> <remote sha>` line per ref.
# Exit 1 only for a merge conflict. Any other failure warns and exits 0,
# because CI is still the gate.

set -uo pipefail

remote="${1:-origin}"
remote_url="${2:-}"
[ -n "${remote_url}" ] || remote_url="$(git remote get-url "${remote}" 2>/dev/null || echo "${remote}")"
base_ref="refs/pre-push/base-$$"
# No credential prompt can hang the push.
export GIT_TERMINAL_PROMPT=0 GH_PROMPT_DISABLED=1

trap 'git update-ref -d "${base_ref}" >/dev/null 2>&1 || true' EXIT

warn() {
    echo "pre-push-conflict-check: warning: $*; skipping the conflict check." >&2
}

# owner/repo of a GitHub URL or a local path, lowercased, to tell whether the
# PR's base repository is the remote being pushed to.
slug() {
    raw_slug "$1" | tr '[:upper:]' '[:lower:]'
}

# owner/repo as the URL spells it, for gh.
raw_slug() {
    local s="${1%/}" repo rest
    s="${s%.git}"
    repo="${s##*[/:]}"
    rest="${s%[/:]*}"
    printf '%s/%s\n' "${rest##*[/:]}" "${repo}"
}

default_branch() {
    local head
    head="$(git ls-remote --symref "${remote_fetch}" HEAD 2>/dev/null | sed -n 's|^ref: refs/heads/\(.*\)[[:space:]]HEAD$|\1|p')"
    if [ -z "${head}" ]; then
        # Only the remote-tracking name carries the `<remote>/` prefix; the
        # ls-remote answer is already a bare branch name (e.g. origin/release).
        head="$(git symbolic-ref --quiet --short "refs/remotes/${remote}/HEAD" 2>/dev/null)"
        head="${head#"${remote}/"}"
    fi
    printf '%s\n' "${head}"
}

remote_slug="$(slug "${remote_url}")"
remote_repo="$(raw_slug "${remote_url}")"
# Where the pushed repository's branches are read from: the remote's name when
# it fetches from the URL being pushed to, otherwise that URL itself, so a
# `remote.<name>.pushurl` that points elsewhere is never compared against the
# fetch URL's branches.
remote_fetch="${remote_url}"
if [ "$(git remote get-url "${remote}" 2>/dev/null)" = "${remote_url}" ]; then
    remote_fetch="${remote}"
fi

# Prints "<base> <url>" of the open PR whose head is branch $1 of the pushed
# repository. It looks in the pushed repository first, then in gh's default
# repository, which holds a fork's PR upstream. `gh pr list --head` matches
# the branch name only (`gh pr view 123` would open PR #123), so the head
# repository must be the pushed one: another repository's PR for a branch of
# the same name (say, origin's while pushing to a second remote) is never used.
open_pr() {
    local scope base url head
    for scope in pushed default; do
        while read -r base url head; do
            if [ -n "${url}" ] && [ "$(slug "${head}")" = "${remote_slug}" ]; then
                printf '%s %s\n' "${base}" "${url}"
                return 0
            fi
        done < <(
            if [ "${scope}" = pushed ]; then
                open_prs "$1" --repo "${remote_repo}"
            else
                open_prs "$1"
            fi
        )
    done
    return 1
}

# Prints "<base> <url> <head owner>/<head repo>" for each open PR with head
# branch $1; the other args go to gh.
open_prs() {
    local branch="$1"
    shift
    gh pr list --head "${branch}" --state open "$@" \
        --json baseRefName,url,headRepository,headRepositoryOwner \
        --jq '.[] | .baseRefName + " " + .url + " " + .headRepositoryOwner.login + "/" + .headRepository.name' \
        2>/dev/null
}

# Prints the local sha this push sends to branch $1 of the pushed remote, if
# it is part of the push.
pushed_sha() {
    local i
    for ((i = 0; i < ${#pushed_branches[@]}; i++)); do
        if [ "${pushed_branches[i]}" = "$1" ]; then
            printf '%s\n' "${pushed_shas[i]}"
            return 0
        fi
    done
    return 1
}

# Returns 1 only when the branch conflicts with its base.
check_branch() {
    local branch="$1" sha="$2" source="${3#refs/heads/}" base="" base_repo="${remote_fetch}" pr url output status base_slug base_sha=""

    if command -v gh >/dev/null 2>&1 && pr="$(open_pr "${branch}")"; then
        base="${pr%% *}"
        url="${pr#* }"
        url="${url%/pull/*}"
        # A fork PR's base lives upstream, not in the fork being pushed to.
        base_slug="$(slug "${url}")"
        if [ "${base_slug}" != "${remote_slug}" ]; then
            base_repo="${url}"
        fi
    fi
    if [ -z "${base}" ]; then
        base="$(default_branch)"
        if [ -z "${base}" ]; then
            warn "can't find the default branch of ${remote}"
            return 0
        fi
    fi
    # Pushing the base itself to its own repository: nothing to merge it into.
    # A fork's same-named branch (main into upstream main) is still checked.
    if [ "${branch}" = "${base}" ] && [ "${base_repo}" = "${remote_fetch}" ]; then
        return 0
    fi

    # The same push also updates the base (`git push origin main feature`, or
    # a stacked base): check against what it pushes there, not the old base.
    if [ "${base_repo}" = "${remote_fetch}" ] && base_sha="$(pushed_sha "${base}")"; then
        if ! git update-ref "${base_ref}" "${base_sha}" >/dev/null 2>&1; then
            warn "can't point ${base_ref} at the pushed ${base} (${base_sha})"
            return 0
        fi
    elif ! git fetch --quiet --no-tags "${base_repo}" "+refs/heads/${base}:${base_ref}" >/dev/null 2>&1; then
        warn "can't fetch ${base} from ${base_repo}"
        return 0
    fi
    # merge-tree also exits 1 for a ref it can't resolve.
    if ! git rev-parse --verify --quiet "${base_ref}^{commit}" >/dev/null ||
        ! git rev-parse --verify --quiet "${sha}^{commit}" >/dev/null; then
        warn "can't resolve ${base} or ${sha}"
        return 0
    fi

    output="$(git merge-tree --write-tree --name-only "${base_ref}" "${sha}" 2>&1)"
    status=$?
    case "${status}" in
    0) return 0 ;;
    1)
        {
            echo "pre-push-conflict-check: ${branch} conflicts with ${base} (${base_repo}) in:"
            # The tree id comes first, then the conflicting files up to a blank line.
            printf '%s\n' "${output}" | sed -n '2,/^$/{/^$/!s/^/  /p;}'
            echo "Merge ${base} into ${branch} and resolve the conflicts before pushing."
            echo "With ${source} checked out (git switch ${source}), run:"
            if [ -n "${base_sha}" ]; then
                # The base comes from this push: the remote still has the old one.
                echo "  git merge ${base_sha}"
            else
                echo "  git fetch ${base_repo} ${base} && git merge FETCH_HEAD"
            fi
        } >&2
        return 1
        ;;
    *)
        warn "git merge-tree failed with exit status ${status} (Git 2.38 or later is needed)"
        return 0
        ;;
    esac
}

result=0
# Read every ref update first: a branch's base may be pushed in the same push.
pushed_branches=()
pushed_shas=()
pushed_sources=()
while read -r local_ref local_sha remote_ref _; do
    [ -n "${local_ref}" ] || continue
    case "${remote_ref}" in
    refs/heads/*) ;;
    *) continue ;; # tags and other refs
    esac
    case "${local_sha}" in
    *[!0]*) ;;
    *) continue ;; # deletion
    esac
    pushed_branches+=("${remote_ref#refs/heads/}")
    pushed_shas+=("${local_sha}")
    pushed_sources+=("${local_ref}")
done

for ((i = 0; i < ${#pushed_branches[@]}; i++)); do
    # shellcheck disable=SC2310 # check_branch's status is the answer.
    check_branch "${pushed_branches[i]}" "${pushed_shas[i]}" "${pushed_sources[i]}" || result=1
done

exit "${result}"
