# TAK Server API suite

Playwright tests for the TAK Server REST API, with no mocks. They run against a
live server and write to it, so they are not part of `uds run test:all`.

| Part | What it covers |
| --- | --- |
| `tests/api/surface.spec.ts` | One test per operation in the server's OpenAPI document: every protected operation rejects a request with no credentials, and every read answers an admin |
| `tests/api/version.spec.ts` | The live server is the recorded release, and its published operations match the recorded surface |
| `tests/api/*.crud.spec.ts` | Create, read, update and delete journeys for missions, data feeds, subscriptions, federation, users, groups, inputs, map layers, device profiles, video, retention, certificates and more |
| `tests/api/contract*.spec.ts` | Responses match the schemas the server publishes |
| `tests/fedhub/` | Federation Hub admin API: read surface, authorization, and opt-in mutations |

## The recorded surface

`openapi/5.7-release-14.json` is the OpenAPI document a server built from
`upstream/takserver` serves at `/v3/api-docs`: 302 paths, 391 operations and 254
schemas. Record it again whenever the submodule moves:

```bash
tests/crud/scripts/record-openapi.sh 5.7-RELEASE-14
```

Record only from a server built from this repository's submodule.

## Running

Use a disposable deployment. These tests create and delete records and change
server-wide settings. If the run is interrupted, cleanup may leave test records
or changed settings behind.

Against a disposable UDS deployment, with the admin client certificate:

```bash
RUN_TAK_API_MUTATION_E2E=1 uds run test:api-crud
```

Against a disposable server, from `tests/`:

```bash
# Admin client certificate on the 8443 connector. TAK_HTTPS_URL is optional
# and enables the per-operation checks for requests with no credentials.
RUN_TAK_API_MUTATION_E2E=1 TAK_CERT_URL=https://takserver-api.uds.dev \
TAK_HTTPS_URL=https://takserver.uds.dev \
TAK_CLIENT_CERT=admin.pem TAK_CLIENT_KEY=admin.key \
pnpm test:crud

# File-auth admin password on the 8446 connector of a standalone server.
RUN_TAK_API_MUTATION_E2E=1 TAK_BASE_URL=https://localhost:8446 TAK_ADMIN_PASSWORD='...' pnpm test:crud
```

Tests of the password grant, password policy and file users skip in certificate
mode. The enrollment endpoints under `/Marti/api/tls` skip there too: the server
serves them on 8446 only.

Federation Hub, with the certificate named in the hub's `authorized_users.yml`:

```bash
FEDHUB_BASE_URL=https://localhost:9100 \
FEDHUB_CLIENT_CERT=admin.pem FEDHUB_CLIENT_KEY=admin.key \
pnpm exec playwright test --config playwright.crud.config.ts --project=fedhub
```

`RUN_FEDHUB_MUTATION_E2E=1` adds the tests that change the hub's policy.

## Results on the public source

On a standalone server and hub built from `upstream/takserver` at
`5.7-RELEASE-14`: 806 passed and 4 skipped with a password, 771 passed and 39
skipped with the admin certificate, and 15 passed against the Federation Hub.
The suite has not yet been run against the deployed UDS package.
