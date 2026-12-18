# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
import unittest
import yaml
from tests.manual_paths import ROOT, RULES, matches


class WorkflowEvents(unittest.TestCase):
    def test_no_automatic_push_or_pr_runs(self):
        directory = ROOT / ".github/workflows"
        allowed = {"workflow_dispatch", "workflow_call", "workflow_run", "schedule",
                   "release", "branch_protection_rule"}
        for path in directory.glob("*.y*ml"):
            with self.subTest(workflow=path.name):
                events = yaml.load(path.read_text(), Loader=yaml.BaseLoader)["on"]
                names = {events} if isinstance(events, str) else set(events)
                self.assertTrue(names)
                if path.stem in {"lint", "codeql", "dependency-review"}:
                    self.assertEqual(events["pull_request"], {"types": ["ready_for_review"]})
                    names.remove("pull_request")
                self.assertFalse(names - allowed, names - allowed)
                if "schedule" in names:
                    self.assertIn("workflow_dispatch", names)
        for name in RULES:
            self.assertTrue((directory / f"{name}.yaml").is_file(), name)

    def test_local_suggestions_respect_exclusions_and_directory_boundaries(self):
        self.assertTrue(matches("atak/scenarios/android-ui.py", RULES["atak-e2e"]))
        self.assertFalse(matches("atak/scenarios/README.md", RULES["atak-e2e"]))
        self.assertTrue(matches("main.py", ["**/*.py"]))
        self.assertFalse(matches("child/main.py", ["*.py"]))
