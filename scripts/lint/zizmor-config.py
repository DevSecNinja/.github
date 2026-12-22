"""Reject line-number ignores in a repository's own zizmor config.

zizmor can ignore a finding by `<file>:<line>` or `<file>:<line>:<column>`
under `rules.<audit>.ignore`. Such an entry goes stale as soon as the workflow
changes: it then silences the wrong line, or nothing. Only file-level entries
(`<file>`) are allowed; waive a single finding with an inline
`# zizmor: ignore[<audit>]` comment, which moves with the code.

Usage: python3 zizmor-config.py <config path>. Prints a workflow error command
for each line-number ignore and exits 1 if it finds any. Run by
scripts/lint/zizmor.sh with the runner's system Python, which ships PyYAML (no
shebang: the API commits that ship it can't set the executable bit).
"""

from __future__ import annotations

import re
import sys

import yaml

LINE_SUFFIX = re.compile(r":\d+(?::\d+)?$")


class LineStr(str):
    """A YAML string that remembers its 1-based line."""

    line = 0


class LineLoader(yaml.SafeLoader):
    """SafeLoader whose strings carry their line, with anchors and merge keys resolved."""


def _line_str(loader: LineLoader, node: yaml.ScalarNode) -> LineStr:
    value = LineStr(loader.construct_scalar(node))
    value.line = node.start_mark.line + 1
    return value


LineLoader.add_constructor("tag:yaml.org,2002:str", _line_str)


def escape_data(value: str) -> str:
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def escape_property(value: str) -> str:
    return escape_data(value).replace(":", "%3A").replace(",", "%2C")


def main(path: str) -> int:
    file = escape_property(path)
    try:
        with open(path, encoding="utf-8") as stream:
            config = yaml.load(stream, Loader=LineLoader)  # noqa: S506 (LineLoader is a SafeLoader subclass)
    except (OSError, ValueError, yaml.YAMLError) as exc:
        reason = escape_data(" ".join(str(exc).split()))
        print(f"::error file={file},title=Unreadable zizmor config::{escape_data(path)} can't be parsed ({reason}).")
        return 1
    rules = config.get("rules") if isinstance(config, dict) else None
    if not isinstance(rules, dict):
        rules = {}
    found = 0
    for audit, rule in rules.items():
        ignores = rule.get("ignore") if isinstance(rule, dict) else None
        for entry in ignores if isinstance(ignores, list) else ():
            if not isinstance(entry, str) or not LINE_SUFFIX.search(entry):
                continue
            found += 1
            line = f",line={entry.line}" if isinstance(entry, LineStr) else ""
            workflow = LINE_SUFFIX.sub("", entry)
            print(
                f"::error file={file}{line},title=zizmor line ignore::"
                + escape_data(
                    f"rules.{audit}.ignore lists '{entry}', a line-number ignore, which goes stale when "
                    f"the workflow changes. Waive the finding with an inline '# zizmor: ignore[{audit}]' "
                    f"comment instead, or ignore the whole file ('{workflow}') with a comment that "
                    "gives the reason."
                )
            )
    if found:
        print(
            f"{found} line-number ignore(s) in {path}. DevSecNinja/.github allows file-level ignores only "
            "(docs/architecture.md, zizmor config)."
        )
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
