"""Exit 0 when the lefthook config in argv[1] extends .lefthook/shared.toml.

Run by scripts/config-sync/sync-files.sh (job sync of
.github/workflows/config-sync.yml). The lefthook config is repo-owned;
config-sync only checks that its top-level `extends` still loads the shared
hooks. The file is parsed in its own format (YAML with the runner's PyYAML,
TOML with tomllib, JSON and JSONC with the standard library after dropping
JSONC comments outside strings), so a commented-out entry doesn't count.
Extended files are followed too (paths from the repository root, globs
expanded, each file once). Exit 1: not extended; exit 2: the file can't be
parsed.
"""

from __future__ import annotations

import fnmatch
import glob
import json
import posixpath
import sys
from pathlib import Path

import tomllib

SHARED = ".lefthook/shared.toml"


def strip_jsonc(text: str) -> str:
    """Drop // and /* */ comments outside strings, and trailing commas."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i : j + 1])
            i = j + 1
        elif text.startswith("//", i):
            i = text.find("\n", i)
            i = n if i < 0 else i
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end < 0:
                raise ValueError("unterminated comment")
            i = end + 2
        else:
            if c in "}]":
                # Drop a trailing comma before the closing bracket.
                k = len(out) - 1
                while k >= 0 and out[k].isspace():
                    k -= 1
                if k >= 0 and out[k] == ",":
                    del out[k]
            out.append(c)
            i += 1
    return "".join(out)


def load(path: Path) -> object:
    text = path.read_text(encoding="utf-8")
    suffix = path.suffix
    if suffix in (".yml", ".yaml"):
        import yaml

        return yaml.safe_load(text)
    if suffix == ".toml":
        return tomllib.loads(text)
    if suffix in (".json", ".jsonc"):
        return json.loads(strip_jsonc(text) if suffix == ".jsonc" else text)
    raise ValueError(f"unknown lefthook config format: {suffix}")


def names_shared(entry: str) -> bool:
    """Whether an extends entry (a path or a glob, as lefthook takes it) names the shared file."""
    parts, shared = posixpath.normpath(entry).split("/"), SHARED.split("/")
    # filepath.Glob semantics: `*` and `?` don't cross a `/`.
    return len(parts) == len(shared) and all(fnmatch.fnmatchcase(s, p) for s, p in zip(shared, parts))


def extends_of(path: Path) -> list[str]:
    config = load(path)
    extends = config.get("extends") if isinstance(config, dict) else None
    if isinstance(extends, str):
        extends = [extends]
    return [entry for entry in extends if isinstance(entry, str)] if isinstance(extends, list) else []


def loads_shared(path: Path, seen: set[str]) -> bool:
    """Follow extends (paths relative to the repository root, globs expanded) to the shared file."""
    for entry in extends_of(path):
        if names_shared(entry):
            return True
        for found in sorted(glob.glob(entry, include_hidden=True)) if glob.has_magic(entry) else [entry]:
            key = posixpath.normpath(found)
            if key in seen or not Path(found).is_file():
                continue
            seen.add(key)
            try:
                if loads_shared(Path(found), seen):
                    return True
            except Exception:  # noqa: BLE001, S112 (an extended file lefthook can't read doesn't load the hooks)
                continue
    return False


def main() -> int:
    path = Path(sys.argv[1])
    try:
        extends_of(path)
    except Exception as error:  # noqa: BLE001 (any parse failure means "can't tell")
        print(f"Can't parse {path}: {error}", file=sys.stderr)
        return 2
    return 0 if loads_shared(path, {posixpath.normpath(str(path))}) else 1


if __name__ == "__main__":
    sys.exit(main())
