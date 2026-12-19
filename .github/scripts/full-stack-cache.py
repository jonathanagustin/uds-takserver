#!/usr/bin/env python3
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
"""Cache only the upstream Full Core build, before any cluster exists."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

FULL = Path('bundle/full')
SPEC = FULL / 'uds-bundle.yaml'
INPUTS = (SPEC, FULL / 'uds-config.yaml', Path('bundle/test-values.yaml'),
          Path('bundle/uds-config.yaml'))


def output(*args):
    return subprocess.check_output(args, text=True, timeout=90).strip()


def resolve(ref, *, allow_missing=False):
    result = subprocess.run(['uds', 'zarf', 'tools', 'registry', 'digest', ref],
                            capture_output=True, text=True, timeout=90)
    if result.returncode:
        if allow_missing and any(code in result.stderr for code in
                                 ('MANIFEST_UNKNOWN', 'NAME_UNKNOWN')):
            return None
        raise ValueError(f'Could not resolve {ref}')
    digest = result.stdout.strip()
    if not re.fullmatch(r'sha256:[a-f0-9]{64}', digest):
        raise ValueError('Invalid registry digest')
    return ref.rsplit(':', 1)[0] + '@' + digest


def identity():
    if (os.getenv('FLAVOR', 'upstream') != 'upstream' or
            os.getenv('DEV_PACKAGE_REUSE', 'true') != 'true' or
            os.getenv('CORE_RESTORE_QUALIFICATION') == 'true' or
            os.getenv('NEXT_MODE') == 'true' or
            any(os.getenv(k) for k in ('CANDIDATE_IMAGE_STATE', 'CREATE_OPTIONS',
                                       'RESOLVED_CREATE_OPTIONS', 'CLI_FEATURES'))):
        raise ValueError('Custom builds require a fresh bundle')
    tak = output('.github/scripts/dev-package.sh', 'ref')
    arch = tak.rsplit(':', 1)[1].split('-')[0]
    if arch not in ('amd64', 'arm64'):
        raise ValueError('Unexpected package architecture')
    refs = output('uds', 'zarf', 'tools', 'yq', '-r',
                  '.packages[] | select(.repository) | .repository + ":" + .ref', SPEC).splitlines()
    with ThreadPoolExecutor(max_workers=4) as pool:
        pins = list(pool.map(resolve, [tak, *refs]))
    inputs = {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in INPUTS}
    data = ['full-v1', output('uds', 'version'), tak, pins, inputs]
    key = arch + '-' + hashlib.sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()
    repo = tak.rsplit('/', 1)[0]
    return repo, key, arch, pins[0]


def verify_archive(archive, arch):
    if archive.is_symlink() or not archive.is_file() or not archive.stat().st_size:
        raise ValueError('Missing or invalid Full Core archive')
    # UDS resolves package refs and local paths during assembly. Check the
    # stable identity and ordered component list against the checked-out spec.
    expected = output('uds', 'zarf', 'tools', 'yq', '-r', '.packages[].name', SPEC).splitlines()
    manifest = subprocess.check_output(['uds', 'inspect', archive, '--no-progress', '--no-color'], timeout=600)
    summary = subprocess.check_output(
        ['uds', 'zarf', 'tools', 'yq', '-M', '-o=json',
         '[.metadata.name, .metadata.version, .metadata.architecture, [.packages[].name]]', '-'],
        input=manifest, timeout=60)
    if json.loads(summary) != ['takserver-full', 'dev', arch, expected]:
        raise ValueError('Unexpected bundle contents')


def cache(mode):
    repo, key, arch, package = identity()
    ref = f'{repo}/takserver-full:{key}'
    name = f'uds-bundle-takserver-full-{arch}-dev.tar.zst'
    if mode == 'ref':
        print(ref)
        return
    if mode == 'restore':
        pinned = resolve(ref)
        with tempfile.TemporaryDirectory(dir=FULL) as tmp:
            subprocess.run(['uds', 'pull', 'oci://' + pinned, '--output', tmp,
                            '--architecture', arch, '--no-progress'], check=True)
            archive = Path(tmp) / name
            verify_archive(archive, arch)
            archive.replace(FULL / name)
        print('Restored', pinned)
        return

    # Only a confirmed miss permits publication. Never replace a known tag.
    existing = resolve(ref, allow_missing=True)
    if existing:
        print('Already cached', existing)
        return

    # Pull by immutable digest so the assembled archive matches the published
    # package even if the initial build lost a concurrent publication race.
    with tempfile.TemporaryDirectory(dir='.') as tmp:
        subprocess.run(['uds', 'zarf', 'package', 'pull', 'oci://' + package,
                        '--output-directory', tmp], check=True)
        flavored = Path(tmp) / f'zarf-package-takserver-{arch}-dev-upstream.tar.zst'
        flavored.replace(f'zarf-package-takserver-{arch}-dev.tar.zst')
    subprocess.run(['uds', 'create', FULL, '--confirm', '--architecture', arch,
                    '--no-progress'], env=dict(os.environ, UDS_CONFIG='bundle/uds-config.yaml'),
                   check=True)
    verify_archive(FULL / name, arch)
    if identity()[1] != key:
        raise ValueError('Package inputs changed during assembly')
    if resolve(ref, allow_missing=True):
        print('Another job populated', ref)
        return
    # The pinned CLI uses --version for the OCI tag while keeping dev inside.
    subprocess.run(['uds', 'publish', FULL / name, 'oci://' + repo,
                    '--version', key, '--no-progress'], check=True)
    print('Cached', resolve(ref))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['ref', 'restore', 'warm'])
    args = parser.parse_args()
    try:
        # The legacy CLI can leave gigabytes of extracted layers in TMPDIR.
        with tempfile.TemporaryDirectory(prefix='full-stack-') as scratch:
            os.environ['TMPDIR'] = scratch
            cache(args.mode)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print('Full stack cache unavailable:', error, file=sys.stderr)
        sys.exit(1)
