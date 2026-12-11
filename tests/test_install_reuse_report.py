# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location(
    'report', pathlib.Path(__file__).parents[1] / '.github/scripts/install-reuse-report.py')
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)

SHA = 'a' * 40


def fake(routes):
    def api(path):
        for key, value in routes.items():
            if key in path:
                return value
        raise ValueError(path)
    return api


def jobs(conclusion='success'):
    return {'jobs': [{'id': 11, 'name': 'validate-install (amd64)', 'conclusion': conclusion},
                     {'id': 12, 'name': 'validate-install (arm64)', 'conclusion': conclusion},
                     {'id': 13, 'name': 'validate-install (amd64, airgap)', 'conclusion': conclusion},
                     {'id': 14, 'name': 'validate-upgrade (amd64)', 'conclusion': 'success'}]}


class ReportTests(unittest.TestCase):
    def test_never_authorizes_and_lists_scenarios(self):
        api = fake({'/commits/': [{'number': 7, 'merged_at': 'x', 'head': {'sha': 'b' * 40}}],
                    'workflows/test.yaml/runs': {'workflow_runs': [
                        {'id': 5, 'run_number': 2, 'run_attempt': 1, 'conclusion': 'success'}]},
                    '/artifacts': {'artifacts': [{'name': f'install-receipt-{n}'} for n in 'abc']},
                    '/annotations': [{'message': 'runner arch=x86_64 kernel=6.8.0-1073-azure ImageOS=ubuntu22 ImageVersion=20261129.378.1'}],
                    '/jobs': jobs()})
        out = report.report(api, 'o/r', SHA, '9')
        self.assertFalse(out['reuse_authorized'])
        self.assertEqual(out['decision'], 'execute-fresh')
        self.assertEqual(sorted(out['push_install']), ['amd64', 'amd64-airgap', 'arm64'])
        self.assertEqual(out['pr_run'], 5)
        self.assertEqual(out['push_prospective'], [])
        for key in ('amd64', 'amd64-airgap', 'arm64'):
            self.assertTrue(out['runner_image_comparison'][key]['equal'])
            self.assertEqual(out['push_install'][key]['image']['kernel'], '6.8.0-1073-azure')
        self.assertEqual(out['blockers'], ['reuse-disabled'])

    def test_no_pull_request(self):
        api = fake({'/commits/': [], '/jobs': jobs('failure'), '/artifacts': {'artifacts': []}})
        out = report.report(api, 'o/r', SHA, '9')
        self.assertIn('no-single-merged-pull-request', out['blockers'])
        self.assertEqual(out['push_install']['amd64']['conclusion'], 'failure')

    def test_missing_receipts_and_runs(self):
        base = {'/commits/': [{'number': 7, 'merged_at': 'x', 'head': {'sha': 'b' * 40}}], '/jobs': jobs(),
                '/artifacts': {'artifacts': []}}
        out = report.report(fake({**base, 'workflows/test.yaml/runs': {'workflow_runs': []}}), 'o/r', SHA, '9')
        self.assertIn('no-successful-pull-request-test-run', out['blockers'])
        runs = {'workflow_runs': [{'id': 5, 'run_number': 1, 'run_attempt': 1, 'conclusion': 'success'}]}
        out = report.report(fake({**base, 'workflows/test.yaml/runs': runs}),
                            'o/r', SHA, '9')
        self.assertIn('fewer-than-three-install-receipts', out['blockers'])

    def test_unknown_image_is_never_equal(self):
        api = fake({'/commits/': [{'number': 7, 'merged_at': 'x', 'head': {'sha': 'b' * 40}}],
                    'workflows/test.yaml/runs': {'workflow_runs': [
                        {'id': 5, 'run_number': 2, 'run_attempt': 1, 'conclusion': 'success'}]},
                    '/artifacts': {'artifacts': []}, '/annotations': [], '/jobs': jobs()})
        out = report.report(api, 'o/r', SHA, '9')
        self.assertFalse(any(v['equal'] for v in out['runner_image_comparison'].values()))


if __name__ == '__main__':
    unittest.main()
