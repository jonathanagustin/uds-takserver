/**
 * Copyright 2026 uds-takserver authors
 * SPDX-License-Identifier: GPL-3.0-only
 */

import { test as base } from '@playwright/test';
import { ApiClient } from '../api/ApiClient.js';
import { config, type TakConfig } from '../config.js';

/**
 * Fixtures give every spec a ready, auto-disposed API client. Credentials come
 * from config (environment-driven).
 */
interface Fixtures {
  /** Authenticated Marti API client (admin client certificate or bearer token). */
  api: ApiClient;
  /** Client with no credentials, for auth-enforcement checks. */
  anonApi: ApiClient;
  creds: TakConfig;
}

export const test = base.extend<Fixtures>({
  api: async ({}, use) => {
    const client = await ApiClient.createAuthenticated();
    await use(client);
    await client.dispose();
  },
  anonApi: async ({}, use) => {
    const client = await ApiClient.createAnonymous();
    await use(client);
    await client.dispose();
  },
  creds: async ({}, use) => {
    await use(config);
  },
});

export { expect } from '@playwright/test';
