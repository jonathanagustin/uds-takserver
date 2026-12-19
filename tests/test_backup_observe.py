# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
import subprocess
import unittest
from pathlib import Path


class BackupObservation(unittest.TestCase):
    def test_samples_are_read_only_and_do_not_log_api_output(self):
        for code, expected in [(0, "ok"), (1, "failed")]:
            with self.subTest(code=code):
                result = subprocess.run(["bash", "-c", """
set -euo pipefail
source tests/backup-observe.sh
say() { echo "$*"; }
k() {
  echo sensitive-response
  echo sensitive-error >&2
  [[ "$*" == 'get --raw /api/v1/namespaces/velero --request-timeout=4s' ]] || return 2
  return "$status"
}
status=$1
backup_sample
""", "sample", str(code)], cwd=Path(__file__).resolve().parents[1],
                    capture_output=True, text=True, check=True)
                self.assertIn(f"result={expected} elapsed_ms=", result.stdout)
                self.assertNotIn("sensitive", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
