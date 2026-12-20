# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
"""Exercise the recovery gate with disposable command doubles."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[1]


class Recovery(unittest.TestCase):
    def drill(self, fault):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            for filename in ("cot.dump", "marker", "source-uid"):
                (work / filename).write_text(filename)
            for binary in ("k3d", "docker", "uds"):
                mock = work / binary
                mock.write_text("""#!/bin/bash
echo "$*" >>events
case "$*" in
  *'get ns kube-system'*) echo "${UID_RESULT}" ;;
  *"get node "*) echo Unknown ;;
  *'pg_restore'*) cat >/dev/null; [[ "$FAULT" != restore ]] ;;
  *'SELECT marker'*) echo "${RESULT}" ;;
  *'create -f -'*) cat >> manifests ;;
esac
""")
                mock.chmod(0o700)
            result = subprocess.run(
                ["bash", ROOT / "tests/reboot/recover.sh"], cwd=work,
                env={"PATH": tmp + ":" + os.environ["PATH"], "GITHUB_ACTIONS": "true",
                     "GITHUB_RUN_ID": "123", "GITHUB_RUN_ATTEMPT": "1", "FAULT": fault,
                     "UID_RESULT": "source-uid" if fault == "uid" else "new",
                     "RESULT": "wrong" if fault == "marker" else "marker"},
                capture_output=True, text=True, timeout=10)
            events = (work / "events").read_text()
            self.assertTrue(events.endswith("cluster delete restore-123-1\n"))
            return result, events

    def test_worker_loss_between_two_restores(self):
        result, events = self.drill("")
        self.assertEqual(result.returncode, 0, result.stderr)
        before, after = events.split("kill k3d-restore-123-1-agent-0")
        self.assertIn("restore-0 -- pg_restore", before)
        self.assertIn("restore-1 -- pg_restore", after)

    def test_failed_drill_does_not_proceed_to_worker_loss(self):
        for fault in ("uid", "restore", "marker"):
            with self.subTest(fault=fault):
                result, events = self.drill(fault)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("kill k3d-", events)

    def test_manual_report_rejects_missing_or_unsuccessful_jobs(self):
        workflow = yaml.safe_load((ROOT / ".github/workflows/production-readiness.yaml").read_text())
        self.assertEqual(list(workflow[True]), ["workflow_dispatch"])
        jobs = workflow["jobs"]
        report = jobs.pop("report")
        self.assertEqual(set(report["needs"]), set(jobs))
        self.assertTrue(jobs["full-core"]["with"]["standard_runner"])
        self.assertTrue(jobs["recovery"]["with"]["qualify"])
        for status in ("success", "skipped", "failure", "cancelled"):
            with tempfile.NamedTemporaryFile() as summary:
                results = {key: {"result": "success"} for key in jobs}
                results["recovery"]["result"] = status
                result = subprocess.run(["bash", "-ec", report["steps"][0]["run"]],
                    env={"GITHUB_STEP_SUMMARY": summary.name, "GITHUB_SHA": "test",
                         "RESULTS": json.dumps(results)}, capture_output=True)
                self.assertEqual(result.returncode == 0, status == "success", result.stderr)
                self.assertIn(status.encode(), summary.read())
