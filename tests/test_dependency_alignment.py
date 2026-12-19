# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
"""Check the pins consumed across different Renovate managers."""
import json
from pathlib import Path
import re
import unittest

import yaml

from tests.test_upgrade_bootstrap import MODULE as bootstrap

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text()


class DependencyAlignment(unittest.TestCase):
    def test_current_core_has_a_reviewed_pepr_pair_and_checkpoint(self):
        pepr = json.loads(read('pepr/package.json'))
        script = read('.github/scripts/deploy-slim-core.sh')
        for path in ('bundle/uds-bundle.yaml', 'bundle/full/uds-bundle.yaml'):
            with self.subTest(bundle=path):
                packages = yaml.safe_load(read(path))['packages']
                refs = [p['ref'] for p in packages if p['name'] == 'core-base']
                version = bootstrap.select_bootstrap(refs, pepr)
                self.assertIn(f'slim_core_version={version}', script.splitlines())
                self.assertRegex(script, rf'(?m)^  \[{re.escape(version)}\]=sha256:[a-f0-9]{{64}}$')

    def test_postgis_base_matches_migration_target_and_packages(self):
        folder = '.github/container-and-chart/postgis'
        dockerfile = read(f'{folder}/Dockerfile')
        entrypoint = read(f'{folder}/docker-entrypoint-upgrade.sh')
        major, = re.findall(r'(?m)^new_major=([0-9]+)$', entrypoint)
        self.assertIn(f'ARG POSTGRES_IMAGE=postgres:{major}-', dockerfile)
        self.assertIn(f'postgresql-{major}-postgis-3-scripts_', dockerfile)
        for arch in ('amd64', 'arm64'):
            self.assertIn(f'--mount=from=postgis{major}-deb-{arch},', dockerfile)
        self.assertIn(f'version="{major}-', read(f'{folder}/build.sh'))

    def test_node_agent_matches_reviewed_server_and_airgap_package(self):
        packages = yaml.safe_load(read('bundle/full/uds-bundle.yaml'))['packages']
        backup, = [p['ref'] for p in packages if p['name'] == 'core-backup-restore']
        # See ADR 0021. Recheck the server image when qualifying a new backup package.
        self.assertEqual(backup, '1.16.0-upstream')
        image = yaml.safe_load(read('charts/takserver/values.yaml'))['backup']['filesystem']['image']
        self.assertEqual(image, 'docker.io/velero/velero:v1.18.4')
        self.assertIn(f'"{image}"', read('zarf.yaml'))

    def test_playwright_clients_and_image_match(self):
        version = json.loads(read('tests/package.json'))['devDependencies']['@playwright/test']
        for path in ('atak/ci/package.json', 'vr/package.json'):
            manifest = json.loads(read(path))
            self.assertEqual({**manifest.get('dependencies', {}), **manifest.get('devDependencies', {})}['playwright'], version)
        images = set()
        for path in ('tasks/test.yaml', 'tests/portal.sh', 'tests/grafana-alerts.sh', 'tests/upgrade.sh'):
            refs = re.findall(r'mcr\.microsoft\.com/playwright:([^\s]+)', read(path))
            self.assertTrue(refs, path)
            images.update(refs)
        self.assertEqual(len(images), 1)
        self.assertRegex(images.pop(), rf'^v{re.escape(version)}@sha256:[a-f0-9]{{64}}$')
