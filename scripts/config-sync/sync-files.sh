#!/usr/bin/env bash
#
# Copies the central config files (and templates) into the calling repository
# (job sync of .github/workflows/config-sync.yml).
# Env: SYNC_TEMPLATES, IGNORE_FILE, SOURCE_DIR.

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
updated=0
source_sha=$(git -C .config-sync-source rev-parse HEAD)
echo "Source: DevSecNinja/.github @ ${source_sha}"
echo "source_sha=${source_sha}" >>"${GITHUB_OUTPUT}"

# Load ignore list (paths relative to repo root, one per line).
ignored=""
if [ -f "${IGNORE_FILE}" ]; then
    ignored=$(cat "${IGNORE_FILE}")
    echo "Loaded ignore list from ${IGNORE_FILE}:"
    while IFS= read -r line; do
        [ -z "${line}" ] && continue
        case "${line}" in \#*) continue ;; *) ;; esac
        echo "  - ${line}"
    done <<<"${ignored}"
fi

is_ignored() {
    local target="$1"
    local pattern trimmed
    [ -z "${ignored}" ] && return 1
    while IFS= read -r pattern; do
        trimmed="${pattern#"${pattern%%[![:space:]]*}"}"
        trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
        [ -z "${trimmed}" ] && continue
        case "${trimmed}" in \#*) continue ;; *) ;; esac
        if [ "${target}" = "${trimmed}" ]; then
            return 0
        fi
    done <<<"${ignored}"
    return 1
}

# Files APM owns in this repository are left alone:
# - paths APM deploys here (`deployed_files` in apm.lock.yaml);
# - files generated from a package (their `<!-- config-sync:
#   source=<owner/repo>` marker) that this repository installs
#   whole through APM, even when its pinned release doesn't ship
#   them, so a later APM upgrade isn't blocked by a config-sync
#   copy. Subpath pins (`virtual_path`) only own what they deploy;
# - files generated from this repository itself.
apm_managed=""
apm_sources=""
if [ -f apm.lock.yaml ]; then
    apm_managed=$(sed -n 's/^[[:space:]]*-[[:space:]]\{1,\}\([^:[:space:]]\{1,\}\)[[:space:]]*$/\1/p' apm.lock.yaml)
    apm_sources=$(awk '
        function flush() { if (repo != "" && !virtual) print tolower(repo); repo = ""; virtual = 0 }
        /^[^[:space:]-]/ { flush(); in_deps = ($0 ~ /^dependencies:/); next }
        !in_deps { next }
        /^- / { flush() }
        { line = $0; sub(/^- /, "  ", line) }
        line ~ /^  repo_url:/ { repo = line; sub(/^  repo_url:[[:space:]]*/, "", repo); sub(/[[:space:]].*/, "", repo) }
        line ~ /^  virtual_path:/ { virtual = 1 }
        END { flush() }
    ' apm.lock.yaml)
fi
self_repo=$(tr '[:upper:]' '[:lower:]' <<<"${GITHUB_REPOSITORY:-}")

apm_owner() {
    local dest="$1" src="$2" source
    if [ -n "${apm_managed}" ] && grep -Fxq -- "${dest}" <<<"${apm_managed}"; then
        echo "deployed by APM, see apm.lock.yaml"
        return 0
    fi
    source=$(sed -n 's/^<!-- config-sync: source=\([^[:space:]]*\) .*/\1/p;/^<!-- config-sync: /q' "${src}" | tr '[:upper:]' '[:lower:]')
    [ -n "${source}" ] || return 1
    if [ -n "${apm_sources}" ] && grep -Fxq -- "${source}" <<<"${apm_sources}"; then
        echo "${source} is installed whole through APM, see apm.lock.yaml"
        return 0
    fi
    if [ "${source}" = "${self_repo}" ]; then
        echo "generated from this repository"
        return 0
    fi
    return 1
}

# A template is not bootstrapped when the repository configures the tool in
# another file already: ruff.toml would take precedence over [tool.ruff] in
# pyproject.toml and silently replace its settings, biome.json would sit
# next to the repository's biome.jsonc, lefthook reads only one main config
# (a .lefthook.toml next to a lefthook.yml would replace it), and Renovate
# would never read a renovate.json5 next to the repository's renovate.json
# (see below).
#
# Prints the repository's lefthook config (any name lefthook reads, a
# symlink too, or a local-only lefthook-local.* without a main one) and
# exits 0, or exits 1 when it has none.
lefthook_config() {
    local ext name names
    # lefthook's own search order: extension first, then name; a local-only
    # config (lefthook-local.*) when there is no main one.
    for names in "lefthook .lefthook .config/lefthook" "lefthook-local .lefthook-local .config/lefthook-local"; do
        for ext in yml yaml json jsonc toml; do
            for name in ${names}; do
                if [ -e "${name}.${ext}" ] || [ -L "${name}.${ext}" ]; then
                    echo "${name}.${ext}"
                    return 0
                fi
            done
        done
    done
    return 1
}
configured_elsewhere() {
    case "$1" in
    renovate.json5)
        if [ "${renovate_config:-}" = renovate.json ]; then
            echo "renovate.json"
            return 0
        fi
        ;;
    ruff.toml)
        if [ -e .ruff.toml ]; then
            echo ".ruff.toml"
            return 0
        fi
        if [ -f pyproject.toml ] && grep -Eq '^[[:space:]]*\[tool\.ruff[].]' pyproject.toml; then
            echo "[tool.ruff] in pyproject.toml"
            return 0
        fi
        ;;
    biome.json)
        for config in biome.jsonc .biome.json .biome.jsonc; do
            if [ -e "${config}" ]; then
                echo "${config}"
                return 0
            fi
        done
        ;;
    .lefthook.toml)
        if config=$(lefthook_config); then
            echo "${config}"
            return 0
        fi
        ;;
    *) ;;
    esac
    return 1
}

sync_tree() {
    local kind="$1"     # "files" or "templates"
    local only="${2:-}" # optional: sync just this path
    local src_root="${SOURCE_DIR}/${kind}"

    if [ ! -d "${src_root}" ]; then
        echo "  (no ${kind} directory in central repo, skipping)"
        return
    fi

    # README.md inside templates/ is documentation, never synced.
    local find_args=()
    if [ "${kind}" = "templates" ]; then
        find_args=(-not -path "${src_root}/README.md")
    fi

    # shellcheck disable=SC2312 # src_root exists (checked above); find failures were never fatal.
    while IFS= read -r src; do
        local rel="${src#"${src_root}/"}"
        local dest="${rel}"
        local reason

        if [ -n "${only}" ] && [ "${dest}" != "${only}" ]; then
            continue
        fi

        # shellcheck disable=SC2310 # is_ignored only tests; its status is the answer.
        if is_ignored "${dest}"; then
            echo "  ⊘ ${dest} (ignored via ${IGNORE_FILE})"
            continue
        fi

        # shellcheck disable=SC2310 # apm_owner only tests; its status is the answer.
        if reason=$(apm_owner "${dest}" "${src}"); then
            echo "  ⊘ ${dest} (${reason})"
            continue
        fi

        # A symlink counts as existing even when it dangles: cp would write
        # the template through it.
        if [ "${kind}" = "templates" ] && { [ -e "${dest}" ] || [ -L "${dest}" ]; }; then
            echo "  ✔ ${dest} already exists (templates are not overwritten)"
            continue
        fi

        # shellcheck disable=SC2310 # configured_elsewhere only tests; its status is the answer.
        if [ "${kind}" = "templates" ] && reason=$(configured_elsewhere "${dest}"); then
            echo "  ✔ ${dest} skipped: configured in ${reason}"
            continue
        fi

        mkdir -p "$(dirname "${dest}")"

        if [ -f "${dest}" ] && cmp -s "${src}" "${dest}"; then
            echo "  ✓ ${dest} is up to date"
            continue
        fi

        if [ -f "${dest}" ]; then
            echo "  ⬆ Updated ${dest}"
        else
            echo "  ➕ Added ${dest}"
        fi
        cp "${src}" "${dest}"
        updated=1
    done < <(find "${src_root}" -type f "${find_args[@]}")
}

echo "=== Syncing config files ==="
sync_tree files

# Renovate reads renovate.json before renovate.json5, so a renovate.json
# would hide the stub. Renovate's onboarding PR adds a bare one (only
# config:recommended): remove it, so the stub (which keeps
# config:recommended through the org preset) or the repo's own
# renovate.json5 takes over. Any other renovate.json is the
# repo's own config: keep it, don't add a stub it would hide, and check it
# below like renovate.json5. Exit 0: bare onboarding config.
bare_onboarding() {
    python3 - "$1" <<'PY'
import json, sys
try:
    config = json.load(open(sys.argv[1], encoding="utf-8"))
except (OSError, ValueError):
    sys.exit(1)
ok = isinstance(config, dict) and set(config) <= {"$schema", "extends"} and config.get("extends") == ["config:recommended"]
sys.exit(0 if ok else 1)
PY
}
# Exit 0 when renovate.json5 can take over from renovate.json: a regular
# file (a symlink may point at the renovate.json about to be removed) that
# the sync PR commits (.gitignore would drop it and keep only the deletion).
stub_replaces_renovate_json() {
    [ -f renovate.json5 ] && [ ! -L renovate.json5 ] && ! git check-ignore -q -- renovate.json5 2>/dev/null
}
renovate_config=renovate.json5
# shellcheck disable=SC2310 # is_ignored, apm_owner, bare_onboarding and stub_replaces_renovate_json only test; their status is the answer.
if [ -f renovate.json ] && ! is_ignored renovate.json5; then
    if ! is_ignored renovate.json && ! apm_owner renovate.json renovate.json >/dev/null &&
        bare_onboarding renovate.json; then
        # Bootstrap the stub first: a central-ref without the template (or an
        # APM-owned renovate.json5) leaves none, and removing renovate.json
        # then would leave the repo with no Renovate config at all.
        echo ""
        stub_created=0
        updated_before="${updated}"
        if [ ! -e renovate.json5 ] && [ ! -L renovate.json5 ]; then
            sync_tree templates renovate.json5
            [ ! -e renovate.json5 ] || stub_created=1
        fi
        if stub_replaces_renovate_json; then
            echo "  ➖ Removed renovate.json (Renovate's bare onboarding config); renovate.json5 replaces it"
            rm renovate.json
            updated=1
        else
            if [ "${stub_created}" = 1 ]; then
                # Not committable: don't leave it behind for later steps.
                rm renovate.json5
                updated="${updated_before}"
            fi
            echo "  ✔ renovate.json kept: no committable renovate.json5 to replace it"
            renovate_config=renovate.json
        fi
    else
        renovate_config=renovate.json
    fi
fi

if [ "${SYNC_TEMPLATES}" = "true" ]; then
    echo ""
    echo "=== Syncing template files (new files only) ==="
    sync_tree templates
else
    # The Renovate stub carries the org defaults, .gitattributes the LF
    # line endings and .lefthook.toml the shared hooks
    # (.lefthook/shared.toml, synced above), so every repo gets them even
    # without sync-templates.
    echo ""
    echo "=== Bootstrapping renovate.json5, .gitattributes and .lefthook.toml (new files only) ==="
    sync_tree templates renovate.json5
    sync_tree templates .gitattributes
    sync_tree templates .lefthook.toml
fi

# .gitattributes is repo-owned as well; only check that LF stays the
# default line ending: the last catch-all (`*`, or the quoted `"*"`) that
# sets or resets `eol` sets `eol=lf` (`-eol`, `!eol` and a bare `eol` drop
# an earlier LF default). A repository that needs another default lists
# .gitattributes in its ignore file, which also skips this check. Exit 0:
# LF default.
lf_default() {
    awk '{ sub(/\r$/, "") }
        $1 == "*" || $1 == "\"*\"" {
            for (i = 2; i <= NF; i++) {
                if ($i ~ /^eol=/) eol = substr($i, 5)
                else if ($i == "eol" || $i == "-eol" || $i == "!eol") eol = ""
            }
        }
        END { exit eol != "lf" }' "$1"
}
# shellcheck disable=SC2310 # is_ignored and lf_default only test; their status is the answer.
if [ -f .gitattributes ] && ! is_ignored .gitattributes && ! lf_default .gitattributes; then
    echo "::warning file=.gitattributes,title=.gitattributes has no LF default::Make \"* text=auto eol=lf\" the last catch-all rule, before the path-specific rules: replace a catch-all that sets another eol (e.g. \"* text=auto eol=crlf\") instead of adding one above it. Every text file is then stored and checked out with LF. Give a path that needs CRLF its own rule (\"eol=crlf\" or \"-text\"). See https://github.com/DevSecNinja/.github/blob/main/config-sync/templates/README.md#gitattributes"
fi

# The lefthook config is repo-owned too; only check that its top-level
# `extends` still loads the shared hooks. lefthook-extends-shared.py parses
# the file in its own format, so a commented-out entry doesn't count (the
# template's header comment names the file too). A repository that runs
# its own hooks instead lists its config in the ignore file, which also
# skips this check. A config the script can't parse only gets a notice:
# lefthook reports that itself.
# shellcheck disable=SC2310 # lefthook_config and is_ignored only test; their status is the answer.
if lefthook_file=$(lefthook_config) && [ -f "${lefthook_file}" ] && ! is_ignored "${lefthook_file}"; then
    shared_status=0
    python3 "${script_dir}/lefthook-extends-shared.py" "${lefthook_file}" || shared_status=$?
    if [ "${shared_status}" = 1 ]; then
        echo "::warning file=${lefthook_file},title=${lefthook_file} does not load the shared hooks::Add \".lefthook/shared.toml\" to its extends and delete the commands the shared file provides. Without it the repo misses the shared pre-commit, commit-msg and pre-push hooks. See https://github.com/DevSecNinja/.github/blob/main/config-sync/templates/README.md#shared-hooks"
    elif [ "${shared_status}" != 0 ]; then
        echo "::notice file=${lefthook_file},title=${lefthook_file} not checked::Config sync can't parse it, so it didn't check that it loads .lefthook/shared.toml."
    fi
fi

# The Renovate config (renovate.json5, or a repo-owned renovate.json) is
# repo-owned; only check that its top-level
# `extends` still pulls in the org defaults. The runner has no JSON5
# parser, so renovate-extends-preset.py tokenizes the file (strings,
# comments, brackets) with the Python standard library. Exit 0: preset
# extended.
extends_preset() {
    python3 "${script_dir}/renovate-extends-preset.py" "$1" "$2"
}
renovate_preset="github>DevSecNinja/.github//.renovate/default.json5"
# shellcheck disable=SC2310 # extends_preset only tests; its status is the answer.
if [ -f "${renovate_config}" ] && ! extends_preset "${renovate_preset}" "${renovate_config}"; then
    echo "::warning file=${renovate_config},title=${renovate_config} does not extend the org preset::Add \"${renovate_preset}\" to extends and keep repo-specific rules below it. Without it the repo misses central Renovate changes. See https://github.com/DevSecNinja/.github/blob/main/config-sync/templates/README.md#renovatejson5"
fi

# Clean up the source checkout so it never lands in a PR.
rm -rf .config-sync-source

echo "updated=${updated}" >>"${GITHUB_OUTPUT}"
