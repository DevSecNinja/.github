#!/usr/bin/env python3
"""Entry point of the Pages preview helpers (see docs/pages-preview.md).

The reusable workflows pages-preview-publish.yml and pages-preview-cleanup.yml
run this with one subcommand per step, for example
`python3 "${RUNNER_TEMP}/devsecninja-pages/scripts/pages/preview/main.py" resolve`.
Everything is read from environment variables, never from arguments, so no
value reaches a shell command line.
"""

import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from pagespreview.cli import main

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
