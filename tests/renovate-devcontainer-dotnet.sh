#!/usr/bin/env bash
#
# Checks the Renovate custom manager for the .NET SDK of the devcontainer
# `dotnet` feature in .renovate/customManagers.json5:
#
# - an exact SDK version (`"version": "10.0.405"`) in the feature's options is
#   tracked as datasource=dotnet-version depName=dotnet-sdk, the dependency the
#   workflow `# renovate:` pins on setup-dotnet use;
# - channel values ("10.0", "lts", "latest", "10.0.4xx"), commented-out
#   declarations and `version` lines, and the `version` of other features are
#   not matched;
# - only devcontainer.json files are scanned;
# - the update is labelled, scoped and typed like other development tooling.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
custom_managers="${repo_root}/.renovate/customManagers.json5"

if ! command -v pyjson5 >/dev/null 2>&1; then
    echo "error: 'pyjson5' not found on PATH. Run via 'mise run test'." >&2
    exit 1
fi

managers="$(
    pyjson5 --as-json "${custom_managers}" |
        jq -c '[.customManagers[] | select(.datasourceTemplate == "dotnet-version")]' |
        tr -d '\r'
)"

MANAGERS="${managers}" python3 - <<'PY'
import json
import os
import re
import sys

managers = json.loads(os.environ["MANAGERS"])
if len(managers) != 1:
    print(f"error: expected 1 devcontainer dotnet manager, found {len(managers)}", file=sys.stderr)
    sys.exit(1)
manager = managers[0]
errors = []

if manager.get("depNameTemplate") != "dotnet-sdk":
    errors.append("depNameTemplate must be dotnet-sdk")
if manager.get("matchStringsStrategy") != "recursive":
    errors.append("matchStringsStrategy must be recursive")
# Renovate runs custom-manager regexes on RE2, which has no lookaround.
for source in manager["matchStrings"]:
    if re.search(r"\(\?<?[=!]", source):
        errors.append(f"lookaround is not supported by Renovate's RE2 engine: {source}")
# Renovate uses JavaScript named groups; Python spells them (?P<name>...).
patterns = [re.compile(s.replace("(?<", "(?P<")) for s in manager["matchStrings"]]


def matches(text, depth=0):
    """(currentValue, replaceString) per dependency, like Renovate's recursive
    strategy: each regex runs on the previous match, and the last match is the
    string Renovate rewrites."""
    found = []
    for m in patterns[depth].finditer(text):
        if depth == len(patterns) - 1:
            found.append((m["currentValue"], m.group(0)))
        else:
            found += matches(m.group(0), depth + 1)
    return found


def extract(text):
    return [value for value, _ in matches(text)]


def update(text, new):
    """Renovate's auto-replace: rewrite currentValue inside replaceString at the
    first occurrence that then extracts the new value."""
    [(current, replace)] = matches(text)
    start = text.find(replace)
    while start != -1:
        candidate = text[:start] + replace.replace(current, new) + text[start + len(replace):]
        if extract(candidate) == [new]:
            return candidate
        start = text.find(replace, start + 1)
    return None


def devcontainer(feature, options):
    return (
        '{\n  "name": "app",\n  "features": {\n'
        f'    "{feature}": {{\n{options}\n    }},\n'
        '    "ghcr.io/devcontainers/features/azure-cli:1": {}\n  }\n}\n'
    )


dotnet = "ghcr.io/devcontainers/features/dotnet:2"
cases = {
    # DevSecNinja/az-vm-start-stop's shape, pinned exactly.
    devcontainer(dotnet, '      "version": "10.0.405"'): ["10.0.405"],
    devcontainer(dotnet, '      "additionalVersions": "8.0",\n      "version": "10.0.405"'): ["10.0.405"],
    devcontainer(dotnet, '      "version": "11.0.100-preview.1.25080.5"'): ["11.0.100-preview.1.25080.5"],
    devcontainer(
        "ghcr.io/devcontainers/features/dotnet:2.2.1@sha256:" + "a" * 64, '      "version": "10.0.405"'
    ): ["10.0.405"],
    devcontainer("ghcr.io/devcontainers/features/dotnet", '      "version": "10.0.405"'): ["10.0.405"],
    devcontainer(dotnet, '      "version": "10.0.405"').replace("\n", "\r\n"): ["10.0.405"],
    '{"features": {"ghcr.io/devcontainers/features/dotnet:2": {"version": "10.0.405"}}}': ["10.0.405"],
    # Moving channels are not pins.
    devcontainer(dotnet, '      "version": "10.0"'): [],
    devcontainer(dotnet, '      "version": "lts"'): [],
    devcontainer(dotnet, '      "version": "latest"'): [],
    devcontainer(dotnet, '      "version": "10.0.4xx"'): [],
    # Runtime versions and other features' versions are not the SDK.
    devcontainer(dotnet, '      "dotnetRuntimeVersions": "10.0.1"'): [],
    devcontainer(dotnet, "").replace(
        '"ghcr.io/devcontainers/features/azure-cli:1": {}',
        '"ghcr.io/devcontainers/features/node:1": { "version": "22.12.0" }',
    ): [],
    devcontainer("ghcr.io/devcontainers/features/dotnet-tools:1", '      "version": "10.0.405"'): [],
    # Commented-out pins (JSONC) are not the installed SDK.
    devcontainer(dotnet, '      // "version": "9.0.100",\n      "version": "10.0.405"'): ["10.0.405"],
    devcontainer(dotnet, '      // "version": "9.0.100",\n      "version": "10.0"'): [],
    devcontainer(dotnet, '      "version": "10.0.405" // was "9.0.100"'): ["10.0.405"],
    # A brace before the version stops the match rather than risk a wrong one.
    devcontainer(dotnet, '      // pin the {SDK} CI uses\n      "version": "10.0.405"'): [],
    # Block comments before the version stop the match too.
    devcontainer(dotnet, '      /*\n      "version": "9.0.100",\n      */\n      "version": "10.0"'): [],
    devcontainer(dotnet, '      /* "version": "9.0.100" */\n      "version": "10.0.405"'): [],
    # A commented-out feature declaration is not installed.
    devcontainer(dotnet, '      "version": "10.0"').replace(
        '    "ghcr.io/devcontainers/features/azure-cli:1"',
        '    // "ghcr.io/devcontainers/features/dotnet:2": { "version": "9.0.100" },\n'
        '    "ghcr.io/devcontainers/features/azure-cli:1"',
    ): [],
    '{\n  "features": {\n    // "ghcr.io/devcontainers/features/dotnet:2": {\n    //   "version": "9.0.100"\n    // }\n  }\n}\n': [],
    # Compact files: slashes inside earlier strings are not comments.
    '{"image": "mcr.microsoft.com/devcontainers/base:ubuntu", "features": {"ghcr.io/devcontainers/features/node:1": {"version": "22.12.0"}, "ghcr.io/devcontainers/features/dotnet:2": {"version": "10.0.405"}}}': ["10.0.405"],
    '{"features": {"ghcr.io/devcontainers/features/dotnet:2": {"additionalVersions": "8.0.100", "version": "8.0.100"}}}': ["8.0.100"],
}
for text, want in cases.items():
    got = extract(text)
    if got != want:
        errors.append(f"{text!r}: want {want}, got {got}")

# Renovate rewrites only the `version` property, never a preceding
# additionalVersions or a commented-out pin with the same value.
for text, want in {
    devcontainer(dotnet, '      "additionalVersions": "8.0.100-preview.7.23376.3",\n      "version": "8.0.100"'):
        devcontainer(dotnet, '      "additionalVersions": "8.0.100-preview.7.23376.3",\n      "version": "8.0.101"'),
    '{"features": {"ghcr.io/devcontainers/features/dotnet:2": {"additionalVersions": "8.0.100", "version": "8.0.100"}}}':
        '{"features": {"ghcr.io/devcontainers/features/dotnet:2": {"additionalVersions": "8.0.100", "version": "8.0.101"}}}',
    devcontainer(dotnet, '      // "version": "8.0.100",\n      "version": "8.0.100"'):
        devcontainer(dotnet, '      // "version": "8.0.100",\n      "version": "8.0.101"'),
}.items():
    got = update(text, "8.0.101")
    if got != want:
        errors.append(f"update {text!r}: want {want!r}, got {got!r}")

file_patterns = [p.strip("/").replace("\\\\", "\\") for p in manager["managerFilePatterns"]]
for path, want in {
    ".devcontainer/devcontainer.json": True,
    ".devcontainer/dotnet/devcontainer.json": True,
    ".devcontainer.json": True,
    "services/api/.devcontainer/devcontainer.json": True,
    "devcontainer.json": False,
    ".devcontainer/devcontainer-lock.json": False,
    ".devcontainer/a/b/devcontainer.json": False,
}.items():
    if any(re.search(p, path) for p in file_patterns) != want:
        errors.append(f"managerFilePatterns: {path} should {'' if want else 'not '}match")

if errors:
    print("error: devcontainer dotnet manager:\n  " + "\n  ".join(errors), file=sys.stderr)
    sys.exit(1)
print("Renovate devcontainer dotnet manager: OK")
PY

# Effective package rules for the SDK update, in the order
# .renovate/default.json5 extends the presets (tests/lib/renovate-effective.jq).
mapfile -t presets < <(
    pyjson5 --as-json "${repo_root}/.renovate/default.json5" |
        jq -r '.extends[] | select(startswith("github>DevSecNinja/.github//.renovate/")) | ltrimstr("github>DevSecNinja/.github//.renovate/")' |
        tr -d '\r'
)
rules="$(
    for preset in "${presets[@]}"; do
        pyjson5 --as-json "${repo_root}/.renovate/${preset}" | jq '.packageRules // []'
    done | jq -s 'add'
)"
base="$(pyjson5 --as-json "${repo_root}/.renovate/base.json5" | jq -c '{minimumReleaseAge}')"
dep='{"manager":"custom.regex","datasource":"dotnet-version","updateType":"patch","packageName":"dotnet-sdk","currentValue":"10.0.405"}'
result="$(jq -c --argjson dep "${dep}" --argjson base "${base}" -f "${repo_root}/tests/lib/renovate-effective.jq" <<<"${rules}")"
jq -e '.enabled == true and .automerge == true and .minimumReleaseAge != null and (.labels | index("renovate/dotnet") != null)' <<<"${result}" >/dev/null || {
    echo "error: devcontainer .NET SDK patch update must keep the soak, automerge and renovate/dotnet label: ${result}" >&2
    exit 1
}
echo "Renovate devcontainer .NET SDK updates: soaked, automerged, labelled"
