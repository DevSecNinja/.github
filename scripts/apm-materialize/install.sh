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

# Prints $1 with YAML scalar quoting removed: a path with ": " or " #" in it is
# written quoted. A double-quoted path with an escape other than \" or \\ (for
# example \u00e9) prints as an empty line, so it is skipped rather than decoded
# to the wrong file.
unquote() {
    local s="$1" sq="'" dq='"' bs="\\" mark=$'\x01' rest
    if [[ "${s}" == "${sq}"*"${sq}" && "${#s}" -ge 2 ]]; then
        s="${s:1:${#s}-2}"
        s="${s//"${sq}${sq}"/"${sq}"}"
    elif [[ "${s}" == "${dq}"*"${dq}" && "${#s}" -ge 2 ]]; then
        s="${s:1:${#s}-2}"
        s="${s//"${bs}${bs}"/"${mark}"}"
        s="${s//"${bs}${dq}"/"${dq}"}"
        rest="${s//[^"${bs}"]/}"
        if [[ -n "${rest}" ]]; then
            s=""
        fi
        s="${s//"${mark}"/"${bs}"}"
    fi
    printf '%s\n' "${s}"
}

# True when no component of $1 is a symlink, so the path is never reached
# through a link, even one that points inside the checkout.
no_symlinks() {
    local current="$1"
    while [ "${current}" != "." ] && [ "${current}" != "/" ]; do
        [ ! -L "${current}" ] || return 1
        current="$(dirname -- "${current}")"
    done
}

executable=()
plain=()
if [ -f apm.lock.yaml ]; then
    paths=()
    while IFS= read -r line; do
        paths+=("$(unquote "${line}")")
    done < <(skill_files)
    # Only the regular files apm recorded: files apm didn't deploy stay, and
    # no path through a symlink is touched.
    for path in "${paths[@]}"; do
        if [ -f "${path}" ] && no_symlinks "${path}" && inside_checkout "${path}"; then
            if [ -x "${path}" ]; then
                executable+=("${path}")
            else
                plain+=("${path}")
            fi
            rm -f -- "${path}"
            echo "removed for redeploy: ${path}"
        fi
    done
    # Then the empty directories left inside the recorded ones.
    for path in "${paths[@]}"; do
        if [ -d "${path}" ] && no_symlinks "${path}" && inside_checkout "${path}"; then
            find "${path}" -depth -type d -empty -delete
        fi
    done
fi

apm --version
# apm 0.38 runs `apm install` as --frozen when CI is set and a lock exists;
# refreshing the lock after an apm.yml change is this job's purpose. Older apm
# doesn't know --no-frozen (and is never frozen), so pass it only when offered.
install_flags=()
install_help="$(apm install --help 2>/dev/null || true)"
if [[ "${install_help}" == *--no-frozen* ]]; then
    install_flags+=(--no-frozen)
fi
apm install "${install_flags[@]}"

# apm writes skill scripts as executable. Give each redeployed file back the
# mode it had, so the materialize PR never carries a mode-only change, which
# the open-pr action's signed API commit can't make.
for path in "${executable[@]}"; do
    if [ -f "${path}" ] && no_symlinks "${path}"; then
        chmod a+x -- "${path}"
    fi
done
for path in "${plain[@]}"; do
    if [ -f "${path}" ] && no_symlinks "${path}"; then
        chmod a-x -- "${path}"
    fi
done

# apm 0.35.0 resolves a new ref to a commit only through the GitHub commits API,
# anonymously first, and a rate-limited answer is not retried with a token. It
# then still exits 0 but writes the dependency without resolved_commit (run
# 47875768404). apm 0.39.3 falls back to `git ls-remote`; do the same here, as
# git's smart HTTP is not under the REST API rate limit. A ref that still has
# no commit fails the step instead of opening a materialize PR with an unpinned
# lock.

# Prints "<n> <host> <repo_url> <resolved_ref>" for each dependency (n counts
# from 1) that has a resolved_ref but no resolved_commit.
unpinned_dependencies() {
    awk '
        function flush() {
            if (n && ref != "" && commit == "") print n, (host == "" ? "github.com" : host), repo, ref
            host = ""; repo = ""; ref = ""; commit = ""
        }
        /^[^[:space:]-]/ { flush(); in_deps = ($0 ~ /^dependencies:/); next }
        !in_deps { next }
        /^- / { flush(); n++ }
        {
            line = $0
            sub(/^- /, "  ", line)
            if (line ~ /^  repo_url: /) { repo = substr(line, 13) }
            else if (line ~ /^  host: /) { host = substr(line, 9) }
            else if (line ~ /^  resolved_ref: /) { ref = substr(line, 17) }
            else if (line ~ /^  resolved_commit: /) { commit = substr(line, 20) }
        }
        END { flush() }
    ' apm.lock.yaml
}

# Prints the commit that ref $3 of https://$1/$2 points to: a peeled annotated
# tag, a tag, then a branch. Anonymous, never prompts for credentials.
ref_commit() {
    local listing
    listing="$(GIT_TERMINAL_PROMPT=0 git -c credential.helper= ls-remote -- "https://$1/$2" \
        "refs/tags/$3" "refs/tags/$3^{}" "refs/heads/$3")" || return 1
    awk -v ref="$3" '
        $2 == "refs/tags/" ref "^{}" { peeled = $1 }
        $2 == "refs/tags/" ref { tag = $1 }
        $2 == "refs/heads/" ref { branch = $1 }
        END { print (peeled != "" ? peeled : (tag != "" ? tag : branch)) }
    ' <<<"${listing}"
}

if [ -f apm.lock.yaml ]; then
    fills=()
    while read -r n host repo ref; do
        # A numeric tag such as 1.0 is written quoted ('1.0').
        host="$(unquote "${host}")"
        repo="$(unquote "${repo}")"
        ref="$(unquote "${ref}")"
        sha="$(ref_commit "${host}" "${repo}" "${ref}")" || sha=""
        if [[ "${sha}" =~ ^[0-9a-f]{40}$ ]]; then
            fills+=("${n}" "${sha}")
            echo "resolved_commit for ${repo}#${ref} from git ls-remote: ${sha}"
        fi
    done < <(unpinned_dependencies)
    if [ "${#fills[@]}" -gt 0 ]; then
        # apm writes resolved_commit right before resolved_ref.
        awk -v fills="${fills[*]}" '
            BEGIN { count = split(fills, f, " "); for (i = 1; i < count; i += 2) sha[f[i]] = f[i + 1] }
            /^[^[:space:]-]/ { in_deps = ($0 ~ /^dependencies:/) }
            in_deps && /^- / { n++ }
            in_deps && /^  resolved_ref: / && (n in sha) { print "  resolved_commit: " sha[n] }
            { print }
        ' apm.lock.yaml >apm.lock.yaml.tmp
        mv apm.lock.yaml.tmp apm.lock.yaml
    fi
    unpinned="$(unpinned_dependencies)"
    if [ -n "${unpinned}" ]; then
        echo "error: these dependencies have no resolved_commit after apm install and git ls-remote" >&2
        echo "(<n> <host> <repo> <ref>):" >&2
        echo "${unpinned}" >&2
        exit 1
    fi
fi
