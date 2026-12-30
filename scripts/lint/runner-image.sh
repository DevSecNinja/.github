#!/usr/bin/env bash
#
# Names the runner image for the mise tools cache key. mise installs pipx
# tools (yamllint, checkov) as virtualenvs on the image's system Python, so
# tools cached on another image (ubuntu24 vs ubuntu26) fail with
# ModuleNotFoundError.
# A step of .github/workflows/lint.yml, run the same way in both lint modes.
# Env: ImageOS (set on GitHub-hosted runners); writes image= to GITHUB_OUTPUT.

set -euo pipefail

image="${ImageOS:-}"
if [ -z "${image}" ] && [ -r /etc/os-release ]; then
    # shellcheck source=/dev/null
    image="$(. /etc/os-release && echo "${ID:-}${VERSION_ID:-}")"
fi
echo "image=${image:-unknown}" >>"${GITHUB_OUTPUT}"
