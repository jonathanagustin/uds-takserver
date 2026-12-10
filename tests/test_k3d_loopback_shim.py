# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

"""The k3d wrapper makes the checkpoint's 80 and 443 mappings loopback-only and changes nothing else."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHIM = ROOT / ".github" / "scripts" / "k3d-loopback-shim.sh"
DEPLOY = ROOT / ".github" / "scripts" / "deploy-slim-core.sh"

# The checkpoint's create step, as in its zarf.yaml (arguments only).
CREATE = ["cluster", "create", "-p", "80:80@server:*", "-p", "443:443@server:*", "--api-port", "6550",
          "--k3s-arg", "--disable=traefik@server:*", "-v", "k3d-uds-k3s:/var/lib/rancher/k3s@server:*", "uds"]


class ShimTests(unittest.TestCase):
    def run_shim(self, args):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            real = root / "real"
            real.mkdir()
            record = root / "args"
            fake = real / "k3d"
            fake.write_text(f'#!/usr/bin/env bash\nprintf \'%s\\n\' "$@" > "{record}"\n')
            fake.chmod(0o755)
            directory = subprocess.run(["bash", str(SHIM)], capture_output=True, text=True, check=True).stdout.strip()
            env = dict(os.environ, PATH=f"{directory}:{real}:{os.environ['PATH']}")
            result = subprocess.run(["bash", "-c", 'k3d "$@"', "k3d", *args], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            return record.read_text().splitlines()

    def test_the_80_and_443_mappings_become_loopback_only(self):
        seen = self.run_shim(CREATE)
        expected = list(CREATE)
        expected[3] = "127.0.0.1:80:80@server:*"
        expected[5] = "127.0.0.1:443:443@server:*"
        self.assertEqual(seen, expected)

    def test_other_arguments_and_commands_pass_through_unchanged(self):
        for args in (["cluster", "delete", "uds"], ["version"], ["cluster", "create", "-p", "8443:8443@server:*", "uds"],
                     ["cluster", "create", "-p", "127.0.0.1:443:443@server:*"]):
            with self.subTest(args=args):
                self.assertEqual(self.run_shim(args), args)

    def test_the_deploy_script_uses_the_shim_only_when_port_443_has_a_listener(self):
        text = DEPLOY.read_text()
        self.assertIn("k3d-loopback-shim.sh", text)
        self.assertIn("bounded 8 list_https_listeners | grep -q LISTEN", text)
        self.assertLess(text.index("report_ci_https_listener \"before Slim Core deployment\""),
                        text.index("k3d-loopback-shim.sh"))


if __name__ == "__main__":
    unittest.main()
