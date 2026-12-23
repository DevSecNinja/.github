#!/usr/bin/env bash
#
# Contract test: the Biome CLI and the `$schema` in biome.json are one release
# (ADR 0020). A schema that differs from the CLI makes Biome report "The
# configuration schema version does not match the CLI version" (code scanning
# alert in DevSecNinja/.github).
#
# Renovate part, evaluated with tests/lib/renovate-effective.jq over the preset
# package rules in the order .renovate/default.json5 extends them:
# - the mise `biome` tool (github-tags biomejs/biome) reads only the
#   `@biomejs/biome@x.y.z` tags, so it gets a real version and is updated at all;
# - every npm @biomejs/biome dependency (the $schema, a mise `npm:` entry, a
#   pre-commit hook's additional_dependencies) soaks the same 14 days as the CLI
#   pin, over the 3-day npm soak of config:best-practices;
# - a major lands in one `biome` PR; non-majors stay in the weekly batch.
#
# Repository part: the pins and schemas in this repository and in the config-sync
# templates must name the same version. Renovate reads two release clocks (npm
# and GitHub) and a missing tag leaves one side behind, so a batch PR could
# propose different versions; this check turns that into a red PR instead of a
# silent mismatch.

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
base="$(pyjson5 --as-json "${repo_root}/.renovate/base.json5" | jq -c '{minimumReleaseAge}')"
[ "$(jq -r '.minimumReleaseAge' <<<"${base}")" = "14 days" ] ||
    fail "base.json5 no longer sets a 14-day soak; the biome rules assume it"
npm_base='{"minimumReleaseAge":"3 days"}'

# --- Renovate rules ---------------------------------------------------------

cli_rule="$(jq -c '[.[] | select(.extractVersion != null and .matchPackageNames == ["biomejs/biome"])]' <<<"${rules}")"
[ "$(jq 'length' <<<"${cli_rule}")" -eq 1 ] ||
    fail "expected exactly one package rule that sets extractVersion for biomejs/biome"
jq -e '.[0] | .matchManagers == ["mise"] and .matchDatasources == ["github-tags"] and .versioning == "semver"' <<<"${cli_rule}" >/dev/null ||
    fail "the biome CLI rule must be scoped to the mise manager and github-tags, and use semver"

extract_version="$(jq -r '.[0].extractVersion' <<<"${cli_rule}")"
for tag in "@biomejs/biome@2.6.10" "@biomejs/biome@3.0.0-beta.1"; do
    version="$(jq -rn --arg re "${extract_version}" --arg tag "${tag}" '[$tag | capture($re).version] | first')"
    [ "${version}" = "${tag#@biomejs/biome@}" ] || fail "extractVersion '${extract_version}' must read ${tag} as ${tag#@biomejs/biome@}, got '${version}'"
done
# Tags of other packages in the same repository must not be read as CLI versions.
for tag in "@biomejs/js-api@6.1.0" "@biomejs/biome-lsp@1.0.0" "cli/v1.9.4" "lsp/v1.7.20231109"; do
    [ "$(jq -rn --arg re "${extract_version}" --arg tag "${tag}" '[$tag | capture($re)] | length')" -eq 0 ] ||
        fail "extractVersion '${extract_version}' must not match the tag ${tag}"
done

check() {
    local name="$1" dep="$2" start="$3" expected="$4" result
    result="$(jq -c --argjson dep "${dep}" --argjson base "${start}" \
        -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules}")"
    jq -e "${expected}" <<<"${result}" >/dev/null || fail "${name}: unexpected effective settings ${result}"
}

dep() {
    printf '{"manager":"%s","datasource":"%s","updateType":"%s","packageName":"%s","currentValue":"%s"}' "$@"
}

soaked='.minimumReleaseAge == "14 days"'
batch='.groupName == "all non-major dependencies"'
biome_group='.groupName == "biome"'

# The pairs that must move together: CLI pin and schema, with the same soak.
for update in patch minor; do
    check "mise biome CLI ${update}" "$(dep mise github-tags "${update}" biomejs/biome 2.6.10)" "${base}" "${soaked} and ${batch}"
    check "biome.json \$schema ${update}" "$(dep custom.jsonata npm "${update}" @biomejs/biome 2.6.10)" "${npm_base}" "${soaked} and ${batch}"
done
check "mise biome CLI major" "$(dep mise github-tags major biomejs/biome 2.6.10)" "${base}" "${soaked} and ${biome_group}"
check "biome.json \$schema major" "$(dep custom.jsonata npm major @biomejs/biome 2.6.10)" "${npm_base}" "${soaked} and ${biome_group}"

# Other ways to name Biome: a mise npm: backend entry and a pre-commit hook.
check "mise npm: backend minor" "$(dep mise npm minor @biomejs/biome 2.6.10)" "${base}" "${soaked} and ${batch}"
check "pre-commit additional_dependencies minor" "$(dep pre-commit npm minor @biomejs/biome 2.6.10)" "${npm_base}" "${soaked} and ${batch}"
check "pre-commit additional_dependencies major" "$(dep pre-commit npm major @biomejs/biome 2.6.10)" "${npm_base}" "${soaked} and ${biome_group}"

# Everything else keeps its own soak and grouping.
check "other npm package minor" "$(dep npm npm minor @biomejs/js-api 6.1.0)" "${npm_base}" '.minimumReleaseAge == "3 days"'
check "other npm package major" "$(dep npm npm major @biomejs/js-api 6.1.0)" "${npm_base}" '.groupName == null'
check "other mise tool major" "$(dep mise github-tags major mvdan/sh 3.15.0)" "${base}" '.groupName == null'

# --- Repository pins and schemas --------------------------------------------

# One CLI pin and one schema per pair; Renovate moves them in the same PR, but
# only this check notices when it does not.
pairs=("." "config-sync/templates")
for dir in "${pairs[@]}"; do
    mise_file="${repo_root}/${dir}/.mise.toml"
    biome_file="${repo_root}/${dir}/biome.json"
    [ -f "${mise_file}" ] || fail "${dir}/.mise.toml not found"
    [ -f "${biome_file}" ] || fail "${dir}/biome.json not found"

    pins="$(tr -d '\r' <"${mise_file}" | awk -F'"' '/^\[/ { in_tools = ($0 ~ /^\[tools\][[:space:]]*$/) } in_tools && /^biome[[:space:]]*=/ { print $2 }')"
    [ "$(wc -l <<<"${pins}")" -eq 1 ] && [ -n "${pins}" ] ||
        fail "${dir}/.mise.toml must pin biome exactly once under [tools], found: '${pins}'"

    schema="$(pyjson5 --as-json "${biome_file}" | tr -d '\r' | jq -r '."$schema" // ""')"
    schema_version="$(sed -nE 's#^https://biomejs\.dev/schemas/([^/]+)/schema\.json$#\1#p' <<<"${schema}")"
    [ -n "${schema_version}" ] || fail "${dir}/biome.json \$schema must be https://biomejs.dev/schemas/<version>/schema.json, got '${schema}'"

    [ "${pins}" = "${schema_version}" ] ||
        fail "${dir}: .mise.toml pins biome ${pins} but biome.json \$schema is ${schema_version}; they must name the same version (ADR 0020). Set the older one to the newer, or both to the latest release that is 14 days old."
done

echo "Biome CLI and schema stay in lock-step: OK"
