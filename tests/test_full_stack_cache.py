# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / '.github/scripts/full-stack-cache.py'
SPEC = importlib.util.spec_from_file_location('full_stack_cache', SCRIPT)
cache = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(cache)


class StackTests(unittest.TestCase):
    def setUp(self):
        env = patch.dict(os.environ, {}, clear=True)
        env.start()
        self.addCleanup(env.stop)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(tmp.name)
        cache.FULL.mkdir(parents=True)
        for item in cache.INPUTS:
            item.write_text('original')

    def test_key_tracks_package_digests_bundle_and_cli(self):
        responses = ['registry/ci/takserver:amd64-test', 'registry/core:v1', 'v0.42.0']

        def identity():
            with patch.object(cache, 'output', side_effect=responses):
                return cache.identity()[1]

        with patch.object(cache, 'resolve', side_effect=lambda ref: ref + '@one'):
            first = identity()
            self.assertEqual(first, identity())
            for item in cache.INPUTS:
                item.write_text('changed')
                self.assertNotEqual(first, identity())
                item.write_text('original')
            for i in range(3):
                responses[i] += '2'
                self.assertNotEqual(first, identity())
                responses[i] = responses[i][:-1]
        with patch.object(cache, 'resolve', side_effect=lambda ref: ref + '@two'):
            self.assertNotEqual(first, identity())

    def test_inspect_is_plain_yaml_on_color_enabled_runners(self):
        archive = cache.FULL / 'bundle.tar.zst'
        archive.write_bytes(b'archive')
        with patch.object(cache, 'output', return_value='takserver'), patch.object(
                subprocess, 'check_output', side_effect=[
                    b'kind: UDSBundle', b'["takserver-full","dev","amd64",["takserver"]]']) as run:
            cache.verify_archive(archive, 'amd64')
            self.assertIn('--no-color', run.call_args_list[0].args[0])
            self.assertIn('-M', run.call_args_list[1].args[0])

    def test_bypass_special_builds(self):
        for name, value in [('CREATE_OPTIONS', '--set'), ('CANDIDATE_IMAGE_STATE', 'fork'),
                            ('CORE_RESTORE_QUALIFICATION', 'true'), ('FLAVOR', 'custom'),
                            ('DEV_PACKAGE_REUSE', 'false'), ('NEXT_MODE', 'true')]:
            with patch.dict(os.environ, {name: value}), self.assertRaises(ValueError):
                cache.identity()

    def test_only_explicit_misses_allow_writes(self):
        with patch.object(subprocess, 'run') as run:
            run.return_value = subprocess.CompletedProcess([], 1, '', 'DENIED')
            with self.assertRaises(ValueError):
                cache.resolve('repo:tag', allow_missing=True)
            run.return_value.stderr = 'MANIFEST_UNKNOWN'
            self.assertIsNone(cache.resolve('repo:tag', allow_missing=True))
            with self.assertRaises(ValueError):
                cache.resolve('repo:tag')
            run.return_value = subprocess.CompletedProcess([], 0, 'mutable', '')
            with self.assertRaises(ValueError):
                cache.resolve('repo:tag', allow_missing=True)

    @patch.object(cache, 'identity', return_value=('registry/ci', 'amd64-key', 'amd64', 'tak'))
    @patch.object(cache, 'resolve', return_value='registry/ci/takserver-full@sha256:' + 'a'*64)
    def test_idempotent_warm_and_atomic_restore(self, resolve, identity):
        dest = cache.FULL / 'uds-bundle-takserver-full-amd64-dev.tar.zst'
        dest.write_bytes(b'working')

        def pull(cmd, **kwargs):
            self.assertEqual(cmd[2], 'oci://' + resolve.return_value)
            (Path(cmd[4]) / dest.name).write_bytes(b'restored')

        with patch.object(subprocess, 'run', side_effect=pull) as run:
            cache.cache('warm')
            run.assert_not_called()
            with patch.object(cache, 'verify_archive', side_effect=ValueError), self.assertRaises(ValueError):
                cache.cache('restore')
            self.assertEqual(dest.read_bytes(), b'working')
            with patch.object(cache, 'verify_archive'):
                cache.cache('restore')
            self.assertEqual(dest.read_bytes(), b'restored')
            self.assertEqual(list(cache.FULL.glob('tmp*')), [])


if __name__ == '__main__':
    unittest.main()
