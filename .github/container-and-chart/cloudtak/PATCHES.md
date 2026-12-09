<!-- Copyright 2026 uds-takserver authors -->
<!-- SPDX-License-Identifier: GPL-3.0-only -->

# Changes to CloudTAK in this image

CloudTAK's own source files are not edited. The image is built from the
upstream build, and the two things below change libraries it depends on. This
file is the record of what is changed and why. An entry in
`dependency-overrides.json` with no row here, or a row with no entry, fails
`tests/test_cloudtak_overrides.py`.

## Library versions

`dependency-overrides.json` is npm's `overrides` format. The build writes it
into the API's `package.json`, runs `npm install`, and then fails unless every
listed library is installed at exactly the listed version.

| Library | Upstream | Image | Why | Remove when |
| --- | --- | --- | --- | --- |
| `node-forge` | 1.4.0 | 1.4.4 | 21 scanner findings, 8 critical or high, cleared by 1.4.3; 1.4.4 fixes GHSA-w73w-hhm4-q25p, published after it. Used by `@tak-ps/node-p12` to read PKCS#12 files. | CloudTAK's lockfile has 1.4.4 or later. |
| `body-parser` | 2.3.0 | 2.4.0 | 1 high finding. Used by Express. | CloudTAK's lockfile has 2.4.0 or later. |
| `request` > `form-data` | 2.3.3 | 2.5.6 | 2 findings, both critical or high. | `request` is gone from the tree, or the lockfile has 2.5.6 or later. |
| `request` > `qs` | 6.5.5 | 6.16.1 | 2 findings, neither critical nor high. 6.16.1 is the version Express already uses in this tree; 6.14.1 cleared those two and has four findings of its own. | `request` is gone from the tree, or the lockfile has 6.16.1 or later for it. |
| `tokml` > `minimist` | 0.1.0 | 0.2.4 | 2 findings, 1 critical or high. | The lockfile has 0.2.4 or later for `tokml`. |
| `minimatch@11.0.9` | 11.0.9 | 11.0.10 | 1 low finding (GHSA-3924-r96c-gp9w, a proto key bypasses the matcher's cache-key weighting), found by the scan on #1113. Only the 11.x copy moves; the 0.3.0, 5.1.9 and 10.2.6 copies stay (see Not changed). | The lockfile has 11.0.10 or later for the 11.x copy. |

Every entry stays on the major version upstream resolved.

## Not changed

These have a published fix only in a different major version, so raising them
could change behavior and each needs its own look:

- `minimatch` 0.3.0 under `tap` (fix in 3.x), `uglify-js` 1.1.1 under
  `burrito` (fix in 2.x), `tough-cookie` 2.5.0 (fix in 4.x), `uuid` 3.4.0
  (fix in 11.x), `glob` 13.0.6 (fix in 14.x), `minimatch` 10.2.6 (fix in 11.x).
- `request` 2.88.2 has a finding with no fixed version. The library is
  deprecated.

## Source patch

| Patch | File it changes | Why | Remove when |
| --- | --- | --- | --- |
| `patch-node-tak.mjs` | `@tak-ps/node-tak/dist/index.js` | Keeps the TLS error listener, so a TLS error does not end the process. | Upstream `@tak-ps/node-tak` keeps the listener. |

## Moving to a new CloudTAK major

Renovate holds a CloudTAK major (a rule in `renovate.json`), so a major is a deliberate port, not a bump.
The same steps apply each time:

1. Read the upstream changelog for the major and list what this image or chart depends on: the
   file store, the basemap tile route (`/uds-basemap/tiles/...` and the bootstrap basemap record),
   the glyph endpoint, the `apply-overrides.mjs` guard against upstream `overrides`, and the paths the
   `Dockerfile` copies.
2. Apply the version change as one commit: the `upstream/cloudtak` submodule and its `.gitmodules`
   tag, `docker-bake.hcl`, `charts/cloudtak/Chart.yaml` and `values.yaml`, `zarf.yaml`, and
   `tests/test_cloudtak_overrides.py`. The `# cloudtak-version` comments mark the strings that move.
3. Let the pull request's checks decide: the image build, the install and retained-state upgrade
   jobs on both architectures, and `tests/cloudtak.spec.ts`, which fetches tiles through the
   bootstrap basemap and checks the server basemap record.
4. Run the retained-state upgrade from the previous major's release before merging, and say in the
   pull request what the checks do not cover.
5. Keep the `matchUpdateTypes: major` rule in `renovate.json`: it stops Renovate raising the next major as a bump, so the next one is also a deliberate port.

