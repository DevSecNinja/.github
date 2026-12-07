#!/usr/bin/env bash
#
# Checks the formatting of every YAML file with yamlfmt.
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: CONFIG_DIR: lint-config-dir; its .yamlfmt.yaml replaces the repository's config.
#      EXCLUDE_PATTERN: lint-yamlfmt-exclude; one path glob per line (passed to find -not -path).

set -eo pipefail

bash "$(dirname "${BASH_SOURCE[0]}")/require-mise-tool.sh" yamlfmt
excludes=()
while read -r pattern; do
    [ -z "${pattern}" ] || excludes+=(-not -path "./${pattern}")
done <<<"${EXCLUDE_PATTERN}"

# xargs -r: with every file excluded, yamlfmt without paths would lint them all.
if [ -n "${CONFIG_DIR}" ] && [ -f "${CONFIG_DIR}/.yamlfmt.yaml" ]; then
    find . \( -name '*.yaml' -o -name '*.yml' \) "${excludes[@]}" -print0 |
        xargs -0 -r mise exec -- yamlfmt -conf "${CONFIG_DIR}/.yamlfmt.yaml" -lint
else
    find . \( -name '*.yaml' -o -name '*.yml' \) "${excludes[@]}" -print0 |
        xargs -0 -r mise exec -- yamlfmt -lint
fi
