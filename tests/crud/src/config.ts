/**
 * Copyright 2026 uds-takserver authors
 * SPDX-License-Identifier: GPL-3.0-only
 */

/**
 * Environment-driven configuration for the API suite.
 *
 * Two ways to authenticate, chosen by what the environment provides:
 *
 *   certificate  TAK_CLIENT_CERT and TAK_CLIENT_KEY name an admin client
 *                certificate. Requests go to TAK_CERT_URL, the 8443 connector.
 *                This is how the UDS package is reached: its users sign in
 *                through Keycloak, so there is no password to grant a token for.
 *   password     TAK_ADMIN_PASSWORD names a file-auth admin. Requests go to
 *                TAK_BASE_URL, the 8446 connector, with a bearer token from the
 *                password grant. This is for a standalone server built from the
 *                same source.
 *
 * Specs that test the password grant itself skip in certificate mode.
 */
export type AuthMode = 'certificate' | 'password';

export interface TakConfig {
  mode: AuthMode;
  /** Base URL every authenticated API request goes to. */
  baseURL: string;
  /**
   * Base URL for requests that carry no credentials. In certificate mode the
   * 8443 connector refuses a client with no certificate during the TLS
   * handshake, so per-operation rejection is tested on the 8446 connector
   * (TAK_HTTPS_URL) when one is given, and skipped when it is not.
   */
  anonymousBaseURL?: string;
  /** Admin client certificate, PEM. Certificate mode only. */
  clientCertificate?: { certPath: string; keyPath: string; passphrase?: string };
  /** File-auth admin. Password mode only. */
  admin: { username: string; password: string };
  /** A deliberately wrong password for negative-path tests. */
  wrongPassword: string;
}

const certPath = process.env.TAK_CLIENT_CERT;
const keyPath = process.env.TAK_CLIENT_KEY;
const mode: AuthMode = certPath && keyPath ? 'certificate' : 'password';

export const config: TakConfig = {
  mode,
  baseURL:
    mode === 'certificate'
      ? (process.env.TAK_CERT_URL ?? 'https://takserver-api.uds.dev')
      : (process.env.TAK_BASE_URL ?? 'https://localhost:8446'),
  anonymousBaseURL:
    mode === 'certificate'
      ? process.env.TAK_HTTPS_URL || undefined
      : (process.env.TAK_BASE_URL ?? 'https://localhost:8446'),
  clientCertificate:
    mode === 'certificate'
      ? { certPath: certPath!, keyPath: keyPath!, passphrase: process.env.TAK_CLIENT_KEY_PASSPHRASE || undefined }
      : undefined,
  admin: {
    username: process.env.TAK_ADMIN_USERNAME ?? 'admin',
    password: process.env.TAK_ADMIN_PASSWORD ?? '',
  },
  wrongPassword: process.env.TAK_WRONG_PASSWORD ?? 'WrongPass000!!',
};

/** True when the suite can ask the server for a password-grant token. */
export const passwordGrantAvailable = mode === 'password';

/** A password that fails TAK's complexity policy, used to assert the policy. */
export const NON_COMPLIANT_PASSWORD = 'atakatak';

/**
 * Statuses that count as refusing a request that carries no credentials.
 *
 * 401 and 403 are the server saying so. In certificate mode two more count,
 * because the server is deployed behind an identity provider with its 8446
 * connector limited to enrollment:
 *
 *   302  a redirect to the login page instead of the resource;
 *   405  the connector does not serve that method at all. On the deployed
 *        package every anonymous POST, PUT and DELETE on 8446 answers 405
 *        (202 operations on the first run). The operation is not performed,
 *        which is what these tests assert. Why the server answers 405 there
 *        and not 401 has not been traced in its source.
 */
export const REJECTED_STATUSES: readonly number[] = mode === 'certificate' ? [401, 403, 302, 405] : [401, 403];
