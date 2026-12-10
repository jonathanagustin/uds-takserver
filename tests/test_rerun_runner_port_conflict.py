# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

"""The port-443 rerun script reruns only a first attempt whose failed job shows the conflict."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / ".github" / "scripts" / "rerun-runner-port-conflict.sh"
WORKFLOW = ROOT / ".github" / "workflows" / "rerun-runner-port-conflict.yaml"

# A stand-in for `gh api`: it ignores --jq and answers the endpoints the script uses
# with already-filtered text from files in $FIXTURES, and records a POST in $FIXTURES/posted.
GH = r"""#!/usr/bin/env bash
set -euo pipefail
args=("$@")
[[ "${args[0]}" == api ]]
if [[ "${args[1]}" == -X ]]; then
  echo "${args[3]}" >> "${FIXTURES}/posted"
  exit 0
fi
flag=no
path="${args[1]}"
if [[ "${path}" == --allow-escape-sequences ]]; then
  flag=yes
  path="${args[2]}"
fi
case "${path}" in
  */actions/runs/*/jobs*) cat "${FIXTURES}/jobs" ;;
  */actions/runs/*) cat "${FIXTURES}/attempt" ;;
  */actions/jobs/*/logs)
    # A job log has colour codes, and gh will not print it without the flag.
    if [[ "${flag}" != yes ]]; then
      echo "the response contains terminal escape sequences; pass --allow-escape-sequences to output it anyway." >&2
      exit 1
    fi
    id="${path#*/jobs/}"; cat "${FIXTURES}/log-${id%/logs}" ;;
  *) exit 1 ;;
esac
"""


class RerunScriptTests(unittest.TestCase):
    def run_script(self, attempt, failed_logs):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            gh = bin_dir / "gh"
            gh.write_text(GH)
            gh.chmod(0o755)
            fixtures = root / "fx"
            fixtures.mkdir()
            (fixtures / "attempt").write_text(str(attempt))
            (fixtures / "jobs").write_text("\n".join(str(job) for job in failed_logs))
            for job, log in failed_logs.items():
                (fixtures / f"log-{job}").write_text(log)
            env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}", FIXTURES=str(fixtures),
                       GITHUB_REPOSITORY="o/r", RUN_ID="42")
            result = subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, check=False)
            posted = (fixtures / "posted").read_text() if (fixtures / "posted").exists() else ""
            return result, posted

    def test_a_first_attempt_with_the_conflict_is_rerun_once(self):
        result, posted = self.run_script(1, {101: "k3d ... failed to bind host port for 0.0.0.0:443:172.18.0.3:443/tcp: address already in use"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("rerun-failed-jobs", posted)

    def test_a_long_log_with_the_conflict_near_the_start_is_still_found(self):
        # grep -q closes the pipe at the first match; with pipefail that used to
        # fail the pipeline for a log larger than the pipe buffer.
        log = "failed to bind host port for 0.0.0.0:443:172.18.0.3:443/tcp\n" + ("x" * 120 + "\n") * 20000
        result, posted = self.run_script(1, {101: log})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("rerun-failed-jobs", posted)

    def test_the_job_log_size_is_reported_so_an_unreadable_log_is_visible(self):
        result, posted = self.run_script(1, {101: "ztunnel never became Ready"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Job 101: read 26 characters of log.", result.stdout)

    def test_a_later_attempt_is_never_rerun(self):
        result, posted = self.run_script(2, {101: "failed to bind host port for 0.0.0.0:443"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(posted, "")

    def test_another_failure_is_left_alone(self):
        result, posted = self.run_script(1, {101: "ztunnel never became Ready"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(posted, "")


class WorkflowShapeTests(unittest.TestCase):
    def test_it_only_looks_at_first_attempts_and_never_checks_out_the_run_head(self):
        text = WORKFLOW.read_text()
        self.assertIn("run_attempt == 1", text)
        self.assertIn("persist-credentials: false", text)
        self.assertIn("default_branch", text)
        self.assertNotIn("head_sha", text)
        self.assertNotIn("secrets.", text)


if __name__ == "__main__":
    unittest.main()
