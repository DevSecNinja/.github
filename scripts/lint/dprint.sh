#!/usr/bin/env bash
#
# Checks formatting with dprint.
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: CONFIG_DIR: lint-config-dir; its dprint.json replaces the repository's config.
#      EXCLUDE_PATTERN: lint-dprint-exclude; one dprint glob per line, added to the config's excludes.

set -eo pipefail

bash "$(dirname "${BASH_SOURCE[0]}")/require-mise-tool.sh" dprint
excludes=()
while read -r pattern; do
    [ -z "${pattern}" ] || excludes+=("${pattern}")
done <<<"${EXCLUDE_PATTERN}"
# --excludes takes every value after it, so it goes last.
[ "${#excludes[@]}" -eq 0 ] || excludes=(--excludes "${excludes[@]}")

if [ -n "${CONFIG_DIR}" ] && [ -f "${CONFIG_DIR}/dprint.json" ]; then
    mise exec -- dprint check \
        --config "${CONFIG_DIR}/dprint.json" \
        --config-discovery=false \
        --allow-no-files "${excludes[@]}"
else
    mise exec -- dprint check --allow-no-files "${excludes[@]}"
fi
