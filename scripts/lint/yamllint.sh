#!/usr/bin/env bash
#
# Lints every YAML file with yamllint.
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: CONFIG_DIR: lint-config-dir; its .yamllint.yaml replaces the repository's config.
#      EXCLUDE_PATTERN: lint-yamllint-exclude; one path glob per line (passed to find -not -path).

set -eo pipefail

bash "$(dirname "${BASH_SOURCE[0]}")/require-mise-tool.sh" yamllint
excludes=()
while read -r pattern; do
    [ -z "${pattern}" ] || excludes+=(-not -path "./${pattern}")
done <<<"${EXCLUDE_PATTERN}"

# xargs -r: yamllint without paths fails, so skip it when every file is excluded.
if [ -n "${CONFIG_DIR}" ] && [ -f "${CONFIG_DIR}/.yamllint.yaml" ]; then
    find . \( -name '*.yaml' -o -name '*.yml' \) "${excludes[@]}" -print0 |
        xargs -0 -r mise exec -- yamllint -c "${CONFIG_DIR}/.yamllint.yaml"
else
    find . \( -name '*.yaml' -o -name '*.yml' \) "${excludes[@]}" -print0 |
        xargs -0 -r mise exec -- yamllint
fi
