# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
"""Suggest manual checks for repository-relative paths. Never dispatch a run."""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES = json.loads((ROOT / ".github/manual-paths.json").read_text())


def manual_paths(name):
    return RULES[name]


def matches(path, patterns):
    included = False
    for pattern in patterns:
        glob = pattern.removeprefix("!")
        regex = re.escape(glob).replace(r"\*\*/", "(?:.*/)?").replace(r"\*\*", ".*").replace(r"\*", "[^/]*")
        if re.fullmatch(regex, path):
            included = not pattern.startswith("!")
    return included


if __name__ == "__main__":
    for name, patterns in RULES.items():
        if any(matches(path, patterns) for path in sys.argv[1:]):
            print(f"{name}.yaml")
