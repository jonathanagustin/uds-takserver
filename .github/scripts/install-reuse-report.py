#!/usr/bin/env python3
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
"""Report-only record of what install reuse would have been, for one main push (#419).

Reads GitHub run metadata only. It verifies no attestation, skips nothing and
never fails the run it describes. The verdict is always "execute-fresh": the
signed-receipt check (install-reuse-shadow.py) is not wired in this step, so
the record carries what is needed to compare later: the real install results
on the push, and the install results and receipt artifacts of the pull request
run that would have been reused.
"""
import json
import os
import re
import subprocess
import sys

REPO_RE = re.compile(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+')
SHA_RE = re.compile(r'[0-9a-f]{40}')
INSTALL_JOB = re.compile(r'^validate-install \((amd64|arm64)(, airgap)?\)$')
IMAGE_NOTE = re.compile(r'runner arch=(\S+) kernel=(\S+) ImageOS=(\S+) ImageVersion=(\S+)')


def gh(path):
    out = subprocess.run(['gh', 'api', path], check=True, capture_output=True, text=True, timeout=60)
    return json.loads(out.stdout)


def runner_image(api, repo, job_id):
    """The runner image and kernel that the job reported in its own annotation, or None."""
    if not isinstance(job_id, int):
        return None
    try:
        for note in api(f'repos/{repo}/check-runs/{job_id}/annotations?per_page=50'):
            match = IMAGE_NOTE.search(note.get('message') or '')
            if match:
                return {'arch': match.group(1), 'kernel': match.group(2),
                        'image_os': match.group(3), 'image_version': match.group(4)}
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        pass
    return None


def install_results(api, repo, run_id):
    jobs = api(f'repos/{repo}/actions/runs/{run_id}/jobs?per_page=100&filter=latest')['jobs']
    found = {}
    for job in jobs:
        match = INSTALL_JOB.match(job['name'])
        if match:
            found[match.group(1) + ('-airgap' if match.group(2) else '')] = {
                'conclusion': job.get('conclusion'),
                'runner': job.get('runner_name') and job.get('labels'),
                'runner_group': job.get('runner_group_name'),
                'image': runner_image(api, repo, job.get('id'))}
    return found


def receipts(api, repo, run_id):
    arts = api(f'repos/{repo}/actions/runs/{run_id}/artifacts?per_page=100')['artifacts']
    return sorted(a['name'] for a in arts if a['name'].startswith('install-receipt-') and not a.get('expired'))


def prospective(api, repo, run_id):
    arts = api(f'repos/{repo}/actions/runs/{run_id}/artifacts?per_page=100')['artifacts']
    return sorted(a['name'] for a in arts if a['name'].startswith('install-prospective-') and not a.get('expired'))


def report(api, repo, sha, run_id):
    blockers = ['reuse-disabled']
    out = {'schema_version': 1, 'mode': 'report-only', 'reuse_authorized': False,
           'decision': 'execute-fresh', 'push_commit': sha, 'push_run': run_id}
    out['push_install'] = install_results(api, repo, run_id)
    out['push_prospective'] = prospective(api, repo, run_id)
    pulls = [p for p in api(f'repos/{repo}/commits/{sha}/pulls') if p.get('merged_at')]
    if len(pulls) != 1:
        blockers.append('no-single-merged-pull-request')
    else:
        pr = pulls[0]
        out['pull_request'] = pr['number']
        runs = api(f"repos/{repo}/actions/workflows/test.yaml/runs?event=pull_request&head_sha={pr['head']['sha']}&per_page=20")
        runs = [r for r in runs['workflow_runs'] if r.get('conclusion') == 'success']
        if not runs:
            blockers.append('no-successful-pull-request-test-run')
        else:
            best = max(runs, key=lambda r: (r['run_number'], r['run_attempt']))
            out['pr_run'] = best['id']
            out['pr_install'] = install_results(api, repo, best['id'])
            out['pr_receipts'] = receipts(api, repo, best['id'])
            # The receipt records only the runner label, so the image and kernel
            # come from each job's own annotation. Equal only when both are known.
            out['runner_image_comparison'] = {
                key: {'pr': out['pr_install'].get(key, {}).get('image'),
                      'push': out['push_install'].get(key, {}).get('image'),
                      'equal': bool(out['pr_install'].get(key, {}).get('image')) and
                      out['pr_install'].get(key, {}).get('image') == out['push_install'].get(key, {}).get('image')}
                for key in sorted(out['push_install'])}
            if len(out['pr_receipts']) < 3:
                blockers.append('fewer-than-three-install-receipts')
    out['blockers'] = blockers
    return out


def main():
    repo, sha, run_id = os.environ['GITHUB_REPOSITORY'], os.environ['PUSH_SHA'], os.environ['PUSH_RUN_ID']
    if not (REPO_RE.fullmatch(repo) and SHA_RE.fullmatch(sha) and run_id.isdigit()):
        print('install-reuse-report: invalid input', file=sys.stderr)
        return 0
    try:
        result = report(gh, repo, sha, run_id)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        result = {'schema_version': 1, 'mode': 'report-only', 'reuse_authorized': False,
                  'decision': 'execute-fresh', 'blockers': ['report-unavailable'], 'error': type(error).__name__}
    print(json.dumps(result, sort_keys=True, indent=2))
    return 0


if __name__ == '__main__':
    sys.exit(main())
