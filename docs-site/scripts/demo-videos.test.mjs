// Copyright 2026 uds-takserver authors
// SPDX-License-Identifier: GPL-3.0-only

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { embedDemoVideos, validateDemoVideoSubjects } from './demo-videos.mjs';

const available = new Set(['demo-deploy.mp4', 'demo-operate-and-trust.mp4']);
const expectedVideos = [
  'demo-deploy.mp4',
  'demo-operate-and-trust.mp4',
  'demo-clip-deploy.mp4',
  'demo-clip-package-ready.mp4',
  'demo-clip-sso.mp4',
  'demo-clip-cloudtak-user.mp4',
  'demo-clip-atak-device.mp4',
  'demo-clip-airgap.mp4',
  'demo-clip-policy.mp4',
  'demo-clip-sync.mp4',
  'demo-clip-secure.mp4',
  'demo-clip-upgrade.mp4',
  'demo-clip-self-healing.mp4',
];
const statement = () => ({ subject: [
  ...expectedVideos.map((name, index) => ({
    name,
    digest: { sha256: index.toString(16).padStart(64, '0') },
  })),
  { name: 'demo-manifest.json', digest: { sha256: 'c'.repeat(64) } },
] });

test('demo provenance selects only the fixed video inventory', () => {
  assert.deepEqual(validateDemoVideoSubjects(statement()), expectedVideos.map((name, index) => ({
    name,
    sha256: index.toString(16).padStart(64, '0'),
  })));
});

test('demo provenance rejects unsafe and unexpected subjects', () => {
  for (const name of [
    'demo.mp4?/../../../astro.config.mjs',
    '../demo-deploy.mp4',
    './demo-deploy.mp4',
    'clips/demo-deploy.mp4',
    'clips\\demo-deploy.mp4',
    'demo-deploy.mp4#fragment',
    'demo%2fdeploy.mp4',
    'demo-deploy.mp4\n',
    'unexpected.mp4',
  ]) {
    const unsafe = statement();
    unsafe.subject[0].name = name;
    assert.throws(() => validateDemoVideoSubjects(unsafe), /unexpected or duplicate subject/);
  }
  const duplicate = statement();
  duplicate.subject[1].name = duplicate.subject[0].name;
  assert.throws(() => validateDemoVideoSubjects(duplicate), /unexpected or duplicate subject/);
});

test('demo provenance requires complete valid digests', () => {
  const incomplete = statement();
  incomplete.subject.pop();
  assert.throws(() => validateDemoVideoSubjects(incomplete), /complete subject inventory/);
  const malformed = statement();
  malformed.subject[0].digest.sha256 = 'not-a-sha256';
  assert.throws(() => validateDemoVideoSubjects(malformed), /invalid sha256/);
});

test('the getting-started guide renders both recordings without download links', () => {
  const guide = readFileSync(new URL('../../docs/getting-started.md', import.meta.url), 'utf8')
    .replace(/[ \t]*<!-- github-only:start -->[\s\S]*?<!-- github-only:end -->[ \t]*\r?\n?(\r?\n)?/g, '');
  assert.doesNotMatch(guide, /\[Download[^\]]*\]/);
  const rendered = embedDemoVideos(guide, available);
  assert.equal((rendered.match(/<video controls preload="none" playsinline/g) ?? []).length, 2);
  for (const name of available) {
    assert.ok(rendered.includes(`<source src="/uds-takserver/demo/${name}" type="video/mp4" />`));
  }
  assert.doesNotMatch(rendered, /^https:\/\/github.com\/user-attachments\/assets\//m);
});

test('a clip on the selected recording release becomes a video with its poster', () => {
  const clip = '[![Deploy](poster.jpg)](https://github.com/example/project/releases/download/demo-run-46824494049-attempt-1/demo-deploy.mp4)';
  const rendered = embedDemoVideos(clip, available);
  assert.match(rendered, /poster="poster.jpg" aria-label="Deploy"/);
  assert.match(rendered, /<source src="\/uds-takserver\/demo\/demo-deploy.mp4"/);
  // A release this build did not select and verify stays a plain link.
  const other = clip.replace('46824494049', '1');
  assert.equal(embedDemoVideos(other, available), other);
});

test('recordings without a verified local asset remain untouched', () => {
  const input = 'https://github.com/user-attachments/assets/7d727d39-b4f1-4251-b440-57c7799c51d1';
  assert.equal(embedDemoVideos(input, new Set()), input);
});

test('historical attachment and poster links retain their existing embedding', () => {
  const attachment = 'https://github.com/user-attachments/assets/historical-id\n\n[Download](https://github.com/example/project/releases/download/demo/demo-deploy.mp4)';
  assert.match(embedDemoVideos(attachment, available), /<source src="\/uds-takserver\/demo\/demo-deploy.mp4"/);
  const poster = '[![Deploy](poster.jpg)](https://github.com/example/project/releases/download/demo/demo-deploy.mp4)';
  assert.match(embedDemoVideos(poster, available), /poster="poster.jpg" aria-label="Deploy"/);
  assert.equal(embedDemoVideos(poster, new Set()), poster);
});
