/**
 * Copyright 2026 uds-takserver authors
 * SPDX-License-Identifier: GPL-3.0-only
 */

import https from 'node:https';
import { expect, test } from '@playwright/test';

/**
 * Authorization behaviour of the Federation Hub API.
 *
 * The hub's `:9100` listener is built by FederationHubUIServer with clientAuth REQUIRE,
 * and SecurityConfig denies the OAuth login routes on that listener while permitting them
 * only on the separate OAuth port. Nothing asserted these guarantees, so a regression that
 * opened the API would have gone unnoticed.
 */

function requestWithoutClientCertificate(url: string) {
  return new Promise<{ status?: number; error?: string }>(resolve => {
    const request = https.get(url, { rejectUnauthorized: false }, response => {
      response.resume();
      resolve({ status: response.statusCode });
    });
    request.on('error', error => resolve({ error: String(error) }));
    request.setTimeout(10_000, () => {
      request.destroy();
      resolve({ error: 'timeout' });
    });
  });
}

test.describe('Federation Hub API authorization', () => {
  test('an authorized certificate reaches the API', async ({ request }) => {
    // Positive control. Without it, a hub that is merely down would make every negative
    // assertion below pass and read as a clean security result.
    const response = await request.get('/api/isAdmin');
    expect(response.status()).toBe(200);
  });

  test('the API refuses a connection that presents no client certificate', async ({ baseURL }) => {
    const result = await requestWithoutClientCertificate(`${baseURL}/api/getBrokerConfig`);

    expect(result.status, 'the API must not answer an anonymous caller').toBeUndefined();
    expect(result.error).toMatch(/certificate|required|SSL|socket|TLS|ECONNRESET|alert/i);
  });

  test('the OAuth login routes are denied on the mutual-TLS listener', async ({ request }) => {
    // SecurityConfig denies these on the main port; they are served only on oauthPort.
    for (const path of ['/api/oauth/login/auth', '/api/oauth/login/redirect?code=x&state=y']) {
      const response = await request.get(path);
      expect(response.status(), path).toBe(403);
    }
  });

  test('the auth-server name is unavailable while OAuth is disabled', async ({ request }) => {
    // FederationHubUIOAuthApi returns NOT_FOUND unless allowOauth is set, which is how the
    // UI decides whether to offer a login button.
    test.skip(
      process.env.RUN_FEDHUB_OAUTH_E2E === '1',
      'OAuth is enabled for this run, so the auth server name is expected to resolve',
    );

    const response = await request.get('/api/oauth/login/authserver');
    expect(response.status()).toBe(404);
  });

  test('unknown paths fall through to the single-page app rather than the API', async ({ request }) => {
    // Recorded because it shapes how API clients must detect errors: an unrecognised
    // /api path returns the Angular shell with 200, not a 404, so callers cannot treat a
    // 200 as proof that an endpoint exists.
    const response = await request.get('/api/thisEndpointDoesNotExist');
    expect(response.status()).toBe(200);
    expect(await response.text()).toContain('<html');
  });
});
