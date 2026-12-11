# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
"""The report-only shadow/decision driver fails soft and never authorizes reuse."""
import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / '.github/scripts/install-reuse-report-shadow.sh'

FAKE_GH = """#!/usr/bin/env bash
case "$1 $2" in
  "run download")
    while [[ $# -gt 0 ]]; do [[ "$1" == -D ]] && dir="$2"; [[ "$1" == -n ]] && name="$2"; shift; done
    mkdir -p "$dir"
    case "$name" in
      install-receipt-*) echo '{"not":"a receipt"}' > "$dir/install-receipt-install-amd64.json" ;;
      install-prospective-*) echo '{}' > "$dir/install-prospective.json" ;;
    esac ;;
  "attestation download") [[ -f "$3" ]] || { echo "open $3: no such file" >&2; exit 2; }; echo '{}' > "sha256:abc.jsonl" ;;
  *) exit 1 ;;
esac
"""


def run(report, fake_gh=True):
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp / 'report.json').write_text(json.dumps(report))
        env = dict(os.environ, GITHUB_REPOSITORY='o/r', PUSH_SHA='a' * 40, PUSH_RUN_ID='9')
        if fake_gh:
            bindir = tmp / 'bin'
            bindir.mkdir()
            gh = bindir / 'gh'
            gh.write_text(FAKE_GH)
            gh.chmod(gh.stat().st_mode | stat.S_IEXEC)
            env['PATH'] = f'{bindir}:{env["PATH"]}'
        # Relative paths, as the workflow passes them (report.json, shadow-out).
        result = subprocess.run([str(SCRIPT), 'report.json', 'out'], cwd=tmp,
                                env=env, capture_output=True, text=True, check=False)
        output = json.loads((tmp / 'out/reuse-report.json').read_text())
        return result, output


@unittest.skipUnless(shutil.which('jq'), 'jq is not installed')
class ShadowDriverTests(unittest.TestCase):
    def test_no_pull_request_run_is_recorded_and_fails_closed(self):
        result, out = run({'push_install': {}, 'push_prospective': []}, fake_gh=False)
        self.assertEqual(result.returncode, 0)
        self.assertFalse(out['reuse_authorized'])
        self.assertEqual(out['decision']['decision'], 'execute-fresh')
        self.assertEqual(set(out['scenario_errors']), {'amd64', 'amd64-airgap', 'arm64'})
        self.assertEqual(out['scenario_errors']['amd64'], 'no-pull-request-run')

    def test_missing_image_comparison_blocks(self):
        result, out = run({'push_install': {}, 'push_prospective': []}, fake_gh=False)
        self.assertIn('runner-image-unknown', out['decision']['blockers'])

    def test_missing_artifacts_are_named(self):
        result, out = run({'pull_request': 7, 'pr_run': 5, 'pr_receipts': [], 'push_prospective': [],
                           'push_install': {}}, fake_gh=False)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(out['scenario_errors']['arm64'], 'receipt-artifact-missing')

    def test_forged_receipt_never_reaches_reuse(self):
        report = {'pull_request': 7, 'pr_run': 5,
                  'pr_receipts': ['install-receipt-X64-online-5-1', 'install-receipt-X64-airgap-5-1',
                                  'install-receipt-ARM64-online-5-1'],
                  'push_prospective': ['install-prospective-X64-online-9-1', 'install-prospective-X64-airgap-9-1',
                                       'install-prospective-ARM64-online-9-1'],
                  'push_install': {'amd64': {'runner': ['ubuntu-22.04']}, 'amd64-airgap': {'runner': ['ubuntu-22.04']},
                                   'arm64': {'runner': ['ubuntu-22.04-arm']}}}
        image = {'arch': 'x86_64', 'image_os': 'ubuntu22', 'image_version': '1', 'kernel': 'k'}
        report['runner_image_comparison'] = {
            'amd64': {'pr': image, 'push': image, 'equal': True},
            'amd64-airgap': {'pr': image, 'push': dict(image, image_version='2'), 'equal': False},
            'arm64': {'pr': image, 'push': image, 'equal': True}}
        result, out = run(report)
        self.assertEqual(result.returncode, 0)
        self.assertIn('runner-image-differs', out['decision']['blockers'])
        # The bundle download must find the receipt (relative paths) and reach the shadow.
        self.assertFalse([v for v in out['scenario_errors'].values() if v.startswith('bundle-download-failed')],
                         out['scenario_errors'])
        self.assertFalse(out['reuse_authorized'])
        self.assertEqual(out['decision']['decision'], 'execute-fresh')


if __name__ == '__main__':
    unittest.main()
