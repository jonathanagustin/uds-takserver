# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

"""The DHI base verification passes only for a signature that names the pinned digest."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / ".github" / "scripts" / "verify-dhi-bases.sh"
DIGEST = "sha256:" + "a" * 64
REF = f"dhi.io/eclipse-temurin:17-debian13@{DIGEST}"

# A stand-in for cosign: it prints $COSIGN_OUT and exits with $COSIGN_EXIT.
COSIGN = """#!/usr/bin/env bash
printf '%s' "${COSIGN_OUT}"
exit "${COSIGN_EXIT:-0}"
"""


def payload(digest=DIGEST, reference="index.docker.io/dhi/eclipse-temurin"):
    return json.dumps([{"critical": {"identity": {"docker-reference": reference},
                                     "image": {"docker-manifest-digest": digest},
                                     "type": "cosign container image signature"}}])


class VerifyDhiBasesTests(unittest.TestCase):
    def run_script(self, out, exit_code=0, dockerfile=f"ARG BASE={REF}\n"):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "bin").mkdir()
            cosign = root / "bin" / "cosign"
            cosign.write_text(COSIGN)
            cosign.chmod(0o755)
            (root / "docker").mkdir()
            (root / "docker" / "Dockerfile").write_text(dockerfile)
            env = dict(os.environ, PATH=f"{root / 'bin'}:{os.environ['PATH']}", COSIGN_OUT=out,
                       COSIGN_EXIT=str(exit_code), DHI_SEARCH_DIR=str(root / "docker"), DHI_KEY="key.pub")
            return subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, check=False)

    def test_a_signature_for_the_pinned_digest_passes(self):
        result = self.run_script(payload())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("signed as index.docker.io/dhi/eclipse-temurin", result.stdout)

    def test_no_signature_fails(self):
        result = self.run_script("", exit_code=1)
        self.assertEqual(result.returncode, 1)
        self.assertIn("NOT VERIFIED", result.stderr)

    def test_a_signature_for_another_digest_or_repository_fails(self):
        for out in (payload(digest="sha256:" + "b" * 64), payload(reference="docker.io/someone/else"),
                    payload(reference="index.docker.io/dhi/another-image")):
            with self.subTest(out=out[:80]):
                result = self.run_script(out)
                self.assertEqual(result.returncode, 1)
                self.assertIn("does not name", result.stderr)

    def test_an_empty_result_or_no_pinned_reference_fails(self):
        self.assertEqual(self.run_script("[]").returncode, 1)
        result = self.run_script(payload(), dockerfile="FROM scratch\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("refusing to pass on nothing", result.stderr)


if __name__ == "__main__":
    unittest.main()
