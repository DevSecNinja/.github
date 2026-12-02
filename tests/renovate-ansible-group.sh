#!/usr/bin/env bash
#
# Contract test: the `ansible` PyPI package and the `pipx:ansible` mise tool
# track the same ansible-build-data release, so groups.json5 groups them into
# one `ansible` PR. Shape only: one rule, matched by these two dep names and
# nothing else, so it can't swallow other updates or be narrowed by accident.
# Its position before the weekly batch is checked by
# tests/renovate-batching-contract.sh.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v pyjson5 >/dev/null 2>&1 || fail "'pyjson5' not found on PATH. Run via 'mise run test'."

rules="$(pyjson5 --as-json "${repo_root}/.renovate/groups.json5" | jq -c '[(.packageRules // [])[] | select(.groupName == "ansible")]')"

[ "$(jq 'length' <<<"${rules}")" -eq 1 ] || fail "expected exactly one rule with groupName ansible in groups.json5"
jq -e '.[0].matchDepNames | sort == ["ansible", "pipx:ansible"]' <<<"${rules}" >/dev/null ||
    fail "the ansible group must match exactly the ansible and pipx:ansible dep names"
jq -e '.[0] | keys - ["description", "groupName", "matchDepNames"] | length == 0' <<<"${rules}" >/dev/null ||
    fail "the ansible group must not be scoped by other matchers or settings"

echo "Renovate ansible group: OK"
