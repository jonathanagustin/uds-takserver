# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

"""Pull-request entry points must cap reusable workflows at read-only authority."""

from pathlib import Path
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / '.github/workflows'
READ_ONLY = {'actions': 'read', 'contents': 'read', 'packages': 'read', 'pull-requests': 'read'}
ENTRYPOINTS = {
    'container-pr.yaml': ('container.yaml',),
    'cloudtak-image-pr.yaml': ('cloudtak-image.yaml',),
    'postgis-image-pr.yaml': ('postgis-image.yaml',),
    'runtime-pr.yaml': ('package.yaml', 'test.yaml'),
    'extended-validation-pr.yaml': ('benchmark.yaml', 'full-core.yaml'),
}
TRUSTED_EVENTS = {
    'container.yaml': {'push', 'workflow_dispatch'},
    'cloudtak-image.yaml': {'push', 'workflow_dispatch'},
    'postgis-image.yaml': {'push', 'workflow_dispatch'},
    'package.yaml': {'push', 'workflow_dispatch'},
    'test.yaml': {'push', 'workflow_dispatch'},
    'benchmark.yaml': {'schedule', 'workflow_dispatch'},
    'full-core.yaml': {'push', 'schedule', 'workflow_dispatch'},
}


def load(name):
    return yaml.safe_load((WORKFLOWS / name).read_text())


def events(document):
    return document.get('on', document.get(True, {}))


class PullRequestWorkflowTrustTests(unittest.TestCase):
    def test_pull_request_callers_are_read_only_and_secretless(self):
        for caller, callees in ENTRYPOINTS.items():
            with self.subTest(caller=caller):
                document = load(caller)
                self.assertEqual(set(events(document)), {'pull_request'})
                self.assertEqual(document['permissions'], READ_ONLY)
                source = (WORKFLOWS / caller).read_text()
                self.assertNotIn('secrets: inherit', source)
                self.assertNotIn('${{ secrets.', source)
                self.assertEqual({Path(job['uses']).name for job in document['jobs'].values()}, set(callees))
                for job in document['jobs'].values():
                    self.assertEqual(job['permissions'], READ_ONLY)
                    self.assertNotIn('secrets', job)

    def test_implementations_cannot_trigger_directly_from_pull_requests(self):
        for callee, trusted in TRUSTED_EVENTS.items():
            with self.subTest(callee=callee):
                document = load(callee)
                configured = set(events(document))
                self.assertIn('workflow_call', configured)
                self.assertNotIn('pull_request', configured)
                self.assertTrue(trusted <= configured)
                self.assertNotIn('head.repo.full_name', (WORKFLOWS / callee).read_text())

    def test_pull_requests_use_candidate_publication_mode(self):
        documents = {name: load(name) for name in TRUSTED_EVENTS}
        self.assertNotIn('pull_request', documents['container.yaml']['env']['PUSH_IMAGES'])
        for name in ('cloudtak-image.yaml', 'postgis-image.yaml'):
            self.assertEqual(documents[name]['jobs']['build']['env']['PUSH_IMAGES'],
                             "${{ github.event_name != 'pull_request' }}")
        publish = next(step for step in documents['package.yaml']['jobs']['package']['steps']
                       if step.get('name') == 'Publish the package under its input key')
        self.assertEqual(publish['if'], "github.event_name != 'pull_request'")


if __name__ == '__main__':
    unittest.main()
