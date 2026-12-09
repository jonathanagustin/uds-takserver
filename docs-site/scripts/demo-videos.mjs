// Copyright 2026 uds-takserver authors
// SPDX-License-Identifier: GPL-3.0-only

const recordings = new Map([
  ['https://github.com/user-attachments/assets/7d727d39-b4f1-4251-b440-57c7799c51d1', 'demo-deploy.mp4'],
  ['https://github.com/user-attachments/assets/2773b517-9793-45b9-811b-147ce0671d69', 'demo-operate-and-trust.mp4'],
]);

const videoNames = Object.freeze([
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
]);
const attestedNames = new Set([...videoNames, 'demo-manifest.json']);

export function validateDemoVideoSubjects(statement) {
  if (!statement || typeof statement !== 'object' || !Array.isArray(statement.subject)) {
    throw new Error('Demo provenance has no subject inventory');
  }
  const digests = new Map();
  for (const subject of statement.subject) {
    const name = subject?.name;
    const digest = subject?.digest?.sha256;
    if (typeof name !== 'string' || !attestedNames.has(name) || digests.has(name)) {
      throw new Error('Demo provenance has an unexpected or duplicate subject');
    }
    if (typeof digest !== 'string' || !/^[0-9a-f]{64}$/.test(digest)) {
      throw new Error(`${name}: demo provenance has an invalid sha256`);
    }
    digests.set(name, digest);
  }
  if (digests.size !== attestedNames.size) {
    throw new Error('Demo provenance does not contain the complete subject inventory');
  }
  return videoNames.map((name) => ({ name, sha256: digests.get(name) }));
}

export function embedDemoVideos(markdown, videos, assetBase = '/uds-takserver') {
  // A README line that is only a user-attachments URL is GitHub's inline
  // player. Known recordings map to their selected release copies; historical
  // pages can still identify the recording through their next download link.
  // A line that is only a poster linking to a demo release video (a chapter
  // clip on a doc page, written as [![alt](poster)](video) so GitHub shows
  // the poster) becomes a <video> with that poster.
  const lines = markdown.split('\n');
  return lines
    .map((line, index) => {
      const clip = line
        .trim()
        .match(/^\[!\[([^\]]*)\]\(([^)\s]+\.(?:jpg|png|webp))\)\]\(https:\/\/github\.com\/[^)\s]+\/releases\/download\/(?:demo|demo-run-44802574418-attempt-1|demo-run-46824494049-attempt-1)\/([\w.-]+\.mp4)\)$/);
      if (clip) {
        if (!videos.has(clip[3])) return line;
        const label = clip[1].replace(/"/g, '&quot;');
        return [
          `<video controls preload="none" playsinline width="1280" height="720" poster="${clip[2]}" aria-label="${label}">`,
          `  <source src="${assetBase}/demo/${clip[3]}" type="video/mp4" />`,
          `</video>`,
        ].join('\n');
      }
      if (!/^https:\/\/github\.com\/user-attachments\/assets\/\S+$/.test(line.trim())) return line;
      const next = lines.slice(index + 1).join('\n').match(/releases\/download\/(?:demo|demo-run-44802574418-attempt-1|demo-run-46824494049-attempt-1)\/([\w.-]+\.mp4)/);
      const name = recordings.get(line.trim()) ?? next?.[1];
      if (!name || !videos.has(name)) return line;
      const base = name.replace(/\.mp4$/, '');
      return [
        `<video controls preload="none" playsinline width="1280" height="720" poster="${assetBase}/demo/${base}.jpg">`,
        `  <source src="${assetBase}/demo/${name}" type="video/mp4" />`,
        `</video>`,
      ].join('\n');
    })
    .join('\n');
}

