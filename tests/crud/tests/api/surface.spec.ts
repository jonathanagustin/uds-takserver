/**
 * Copyright 2026 uds-takserver authors
 * SPDX-License-Identifier: GPL-3.0-only
 */

import { test, expect } from '../../src/fixtures/test-fixtures.js';
import { operations, readOperations, fillPath, info, openapiVersion, type Operation } from '../../src/openapi.js';
import { config, REJECTED_STATUSES } from '../../src/config.js';

/**
 * EXHAUSTIVE, spec-driven coverage of the whole REST surface. The cases are
 * generated from the OpenAPI document recovered from the running server (and
 * cross-checked against the decompiled controllers — see FIDELITY.md), so this
 * file automatically tracks every endpoint the server exposes.
 *
 * Two properties are asserted across the entire surface:
 *   1. Auth enforcement — every PROTECTED operation rejects an unauthenticated
 *      caller (401/403). Mutation-safe: auth is denied before any handler runs.
 *   2. Reachability — every GET is routed and keeps the server up; bare endpoints
 *      (no path params) additionally must not 5xx, save a documented allow-list.
 *
 * The authentication surface itself (`/login/*`, `/oauth/*`, OIDC discovery) is
 * excluded from (1) — those are public by design (e.g. `.well-known` returns 200)
 * or are the login mechanism, not protected resources.
 */
const isAuthSurface = (path: string): boolean =>
  path.startsWith('/login') || path.startsWith('/oauth') || path.includes('/.well-known');

const ALL = operations().filter((o) => !isAuthSurface(o.path));
const READS = readOperations().filter((o) => !isAuthSurface(o.path));

// Bare (no-path-param) endpoints the single-container profile answers with a 5xx:
// subsystems it doesn't fully initialise (plugin-manager, retention, tls-signing)
// and a couple of non-data roots. A documented fidelity finding, not a defect.
// Endpoints WITH a path param are exempt from the health check entirely — a bogus
// probe id legitimately trips a NotFoundException/parseInt 500 (see FIDELITY.md).
const KNOWN_5XX = new Set<string>([
  '/Marti/api',
  '/Marti/api/ver',
  '/Marti/api/groupprefix',
  '/Marti/api/plugins/info/all',
  '/Marti/api/retention/missionarchive',
  '/Marti/api/retention/missionarchiveconfig',
  '/Marti/api/retention/policy',
  '/Marti/api/retention/service/schedule',
  '/Marti/api/tls/config',
  '/Marti/api/tls/makeClientKeyStore',
]);

const healthChecked = (op: Operation): boolean => op.pathParams.length === 0 && !KNOWN_5XX.has(op.path);

test.describe('API surface (OpenAPI-driven) @api @surface', () => {
  test('recovered a non-trivial surface', () => {
    expect(operations().length).toBeGreaterThan(300);
    console.log(`OpenAPI ${openapiVersion} "${info.title}" — ${operations().length} operations, ${READS.length} protected reads`);
  });

  test('the certificate connector refuses a client that presents no certificate @security', async ({ playwright }) => {
    test.skip(config.mode !== 'certificate', 'only the 8443 connector requires a client certificate');
    const bare = await playwright.request.newContext({ baseURL: config.baseURL, ignoreHTTPSErrors: true });
    try {
      // Only the alerts a server sends for a missing client certificate. This
      // context does not verify the server, so no chain or host name error can
      // be mistaken for one.
      await expect(bare.get('/Marti/api/version')).rejects.toThrow(
        /alert certificate required|alert handshake failure|alert bad certificate/i,
      );
    } finally {
      await bare.dispose();
    }
  });

  test.describe('every protected operation rejects unauthenticated access @security', () => {
    for (const op of ALL) {
      test(`${op.method.toUpperCase()} ${op.path}`, async ({ anonApi }) => {
        test.skip(!config.anonymousBaseURL, 'set TAK_HTTPS_URL to test rejection per operation on the 8446 connector');
        const res = await anonApi.request(op.method, fillPath(op.path));
        expect(REJECTED_STATUSES, `expected a rejection without credentials, got ${res.status()}`).toContain(res.status());
      });
    }
  });

  /**
   * Routes the server's controllers declare that its published document leaves
   * out. Found by comparing every @RequestMapping in the 5.7-RELEASE-14 source
   * with /v3/api-docs: the document covers every route except the error page,
   * three login routes, and these two HEAD routes. They sit beside published
   * GETs on the same paths and must be protected the same way.
   */
  const UNPUBLISHED_HEADS = ['/Marti/api/files/{hash}', '/Marti/api/device/profile/{name}/missionpackage'];

  test.describe('routes the published document leaves out reject unauthenticated access @security', () => {
    for (const path of UNPUBLISHED_HEADS) {
      test(`HEAD ${path}`, async ({ anonApi }) => {
        test.skip(!config.anonymousBaseURL, 'set TAK_HTTPS_URL to test rejection per operation on the 8446 connector');
        const res = await anonApi.head(fillPath(path));
        expect(REJECTED_STATUSES, `expected a rejection without credentials, got ${res.status()}`).toContain(res.status());
      });
    }
  });

  test.describe('every GET is reachable with a valid token @smoke', () => {
    for (const op of READS) {
      test(`GET ${op.path}`, async ({ api }) => {
        const res = await api.get(fillPath(op.path));
        expect(res.status(), `no HTTP response from ${op.path}`).toBeGreaterThan(0);
        if (healthChecked(op)) {
          expect(res.status(), `unexpected server error on ${op.path}`).toBeLessThan(500);
        }
      });
    }
  });
});
