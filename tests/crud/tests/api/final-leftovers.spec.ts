/**
 * Copyright 2026 uds-takserver authors
 * SPDX-License-Identifier: GPL-3.0-only
 */

import { randomUUID } from 'node:crypto';
import { test, expect } from '../../src/fixtures/test-fixtures.js';
import { ApiClient } from '../../src/api/ApiClient.js';
import { FileUserApi } from '../../src/api/FileUserApi.js';
import { PluginApi } from '../../src/api/PluginApi.js';
import { uniqueId } from '../../src/unique.js';

const body = async <T>(response: { json(): Promise<unknown> }): Promise<T> =>
  ((await response.json()) as { data: T }).data;

/**
 * Users made in bulk, moved between groups, and removed. Runs with either
 * login: the admin makes the users and never signs in as them.
 */
test.describe.serial('Bulk user journey @api @crud @fileuser', () => {
  // Letters and digits only: the expression is also the user name pattern.
  const stem = `e2eb${randomUUID().replace(/-/g, '').slice(0, 8)}`;
  const users = [`${stem}1`, `${stem}2`];
  const group = uniqueId('e2e-bulk');
  const second = uniqueId('e2e-bulk2');

  test.afterAll(async () => {
    const client = await ApiClient.createAuthenticated();
    for (const user of users) await new FileUserApi(client).remove(user).catch(() => {});
    await client.dispose();
  });

  test('an expression without [N] is refused', async ({ api }) => {
    const res = await api.post('/user-management/api/new-users', { usernameExpression: stem, startN: 1, endN: 2, groupList: [group] });
    expect(res.status()).toBeGreaterThanOrEqual(400);
  });

  test('CREATE two users from one expression, each with a generated password', async ({ api }) => {
    const res = await api.post('/user-management/api/new-users', {
      usernameExpression: `${stem}[N]`, startN: 1, endN: 2, groupList: [group], groupListIN: [], groupListOUT: [],
    });
    expect(res.status(), await res.text()).toBe(200);
    const created = (await res.json()) as { username: string; password: string }[];
    expect(created.map(u => u.username)).toEqual(users);
    expect(new Set(created.map(u => u.password)).size).toBe(2);
    for (const user of users) {
      const groups = (await (await new FileUserApi(api).getGroups(user)).json()) as { groupList: string[] };
      expect(groups.groupList).toEqual([group]);
    }
  });

  test('UPDATE a group by naming its members adds the group to that user only', async ({ api }) => {
    const res = await api.put('/user-management/api/update-group-users', {
      groupname: second, usersInGroupList: [users[0]], usersInGroupListIN: [], usersInGroupListOUT: [],
    });
    expect(res.status(), await res.text()).toBe(200);
    const files = new FileUserApi(api);
    expect(((await (await files.getGroups(users[0])).json()) as { groupList: string[] }).groupList.sort()).toEqual([group, second].sort());
    expect(((await (await files.getGroups(users[1])).json()) as { groupList: string[] }).groupList).toEqual([group]);

    const unknown = await api.put('/user-management/api/update-group-users', {
      groupname: second, usersInGroupList: [uniqueId('e2e-nouser')], usersInGroupListIN: [], usersInGroupListOUT: [],
    });
    expect(unknown.status()).toBe(400);
  });

  test("an administrator can set another user's active groups", async ({ api }) => {
    const res = await api.put('/Marti/api/groups/activeForce', [{ name: second, direction: 'IN', active: true }], { username: users[0] });
    expect(res.status()).toBe(200);
  });

  test('DELETE both users', async ({ api }) => {
    for (const user of users) expect((await new FileUserApi(api).remove(user)).status(), user).toBe(200);
  });
});

test.describe('Mission delete by guid @api @crud @missions', () => {
  test('a mission is removed through the collection route with its guid', async ({ api }) => {
    const name = uniqueId('e2e-byguid');
    const creatorUid = 'e2e-byguid-creator';
    const created = await api.put(`/Marti/api/missions/${name}`, undefined, { creatorUid, tool: 'public' });
    expect(created.status()).toBe(201);
    const guid = (await body<{ guid: string }[]>(created))[0].guid;
    const res = await api.delete('/Marti/api/missions', { guid, creatorUid, deepDelete: true });
    expect(res.status(), await res.text()).toBe(200);
    expect((await body<{ name: string }[]>(res))[0].name).toBe(name);
    expect([404, 410]).toContain((await api.get(`/Marti/api/missions/${name}`)).status());
  });

  test('a mission map layer cannot be written on this version', async ({ api }) => {
    // POST and PUT both answer 500 with an empty message for a layer body the
    // server-wide map layer route accepts. The cause is not established, so
    // this records the behavior without claiming to explain it.
    const name = uniqueId('e2e-mml');
    const creatorUid = 'e2e-mml-creator';
    const created = await api.put(`/Marti/api/missions/${name}`, undefined, { creatorUid, tool: 'public' });
    const guid = (await body<{ guid: string }[]>(created))[0].guid;
    const layer = { name: 'e2e-layer', type: 'WMS', url: 'https://example.invalid/wms', enabled: true };
    try {
      for (const base of [`/Marti/api/missions/${name}`, `/Marti/api/missions/guid/${guid}`]) {
        expect((await api.post(`${base}/maplayers`, layer, { creatorUid })).status(), `POST ${base}`).toBe(500);
        expect((await api.put(`${base}/maplayers`, layer, { creatorUid })).status(), `PUT ${base}`).toBe(500);
      }
    } finally {
      await api.delete(`/Marti/api/missions/${name}`, { creatorUid, deepDelete: true });
    }
  });
});

/**
 * Single calls to the operations nothing else reaches. Most answer for a
 * feature this deployment does not configure (LDAP, e-mail registration, XMPP),
 * and the test records what an unconfigured server says.
 */
test.describe('Operations behind features that are not configured @api @leftovers', () => {
  test('LDAP group lookups fail or come back empty without a directory', async ({ api }) => {
    expect((await api.get('/Marti/api/groupprefix')).status()).toBe(500);
    expect((await api.get('/Marti/api/groups', { groupNameFilter: 'e2e' })).status()).toBe(500);
    const members = await api.get('/Marti/api/groups/members', { groupNameFilter: 'e2e' });
    expect(members.status()).toBe(200);
    expect(await body(members)).toBe(0);
    const probe = await api.post('/Marti/api/authentication/config');
    expect(probe.status()).toBe(500);
    expect(await body(probe)).toBe('Auth config testing failed');
  });

  test('e-mail registration is closed', async ({ api }) => {
    const pending = await api.get('/register/admin/users');
    expect(pending.status()).toBe(200);
    expect(await pending.json()).toEqual([]);
    expect((await api.get(`/register/token/${uniqueId('e2e-notoken')}`)).status()).toBe(403);
    expect((await api.post('/register/user', undefined, { emailAddress: 'e2e@example.invalid', token: 'e2e' })).status()).toBe(403);
    expect((await api.post('/register/admin/invite', undefined, { emailAddress: 'e2e@example.invalid', group: 'e2e' })).status()).toBe(500);
  });

  test('XMPP file transfer and the token page are forbidden', async ({ api }) => {
    const path = `/Marti/api/xmpp/transfer/${uniqueId('e2e-xmpp')}/e2e.txt`;
    expect((await api.putRaw(path, Buffer.from('e2e'), 'application/octet-stream')).status()).toBe(403);
    expect((await api.get(path)).status()).toBe(403);
    expect((await api.get('/token/access')).status()).toBe(403);
  });

  test('the legacy version route and missing files answer with an error, not a hang', async ({ api }) => {
    expect((await api.get('/Marti/api/ver')).status()).toBe(500);
    expect((await api.get('/Marti/api/iconimage', { cotType: 'a-f-G' })).status()).toBe(404);
    expect((await api.get(`/Marti/api/icon/${uniqueId('e2e-noset')}/group/dot.png`)).status()).toBe(404);
    const profile = `/Marti/api/device/profile/${uniqueId('e2e-noprofile')}/missionpackage`;
    expect((await api.get(profile)).status()).toBe(500);
    // HEAD answers 200 for the same profile the GET fails on.
    expect((await api.head(profile)).status()).toBe(200);
  });

  test('a polygon search over data feeds takes its points in the request body', async ({ api }) => {
    const res = await api.getWithBody('/Marti/api/datafeeds/bounds/polygon', ['0,0', '0,1', '1,1', '0,0']);
    expect(res.status()).toBe(200);
    expect(Array.isArray(await body(res))).toBe(true);
  });

  test('a streaming data feed is refused through the legacy create route', async ({ api }) => {
    // 500 with an empty message for a body modeled on a working input. The
    // cause is not established; the predicate feed route is the one that works.
    const res = await api.post('/Marti/api/datafeeds', {
      name: uniqueId('e2e-sfeed'), type: 'Streaming', protocol: 'tls', port: 18190, auth: 'X_509', coreVersion: 2,
      tag: ['e2e'], archive: false, sync: false, filtergroup: ['__ANON__'],
    });
    expect(res.status()).toBe(500);
  });

  test('per-client calls for a client that is not connected', async ({ api }) => {
    const uid = uniqueId('e2e-noclient');
    expect((await api.post(`/Marti/api/subscriptions/incognito/${uid}`)).status()).toBe(200);
    expect((await api.delete(`/Marti/api/subscriptions/${uid}/filter`)).status()).toBe(500);
  });

  test('starting every plugin with none loaded reports true and loads none', async ({ api }) => {
    const plugins = new PluginApi(api);
    expect(await body(await plugins.setAllStarted(true))).toBe(true);
    expect(await body(await plugins.list())).toEqual([]);
  });

  test('logout answers without a session to end', async ({ anonApi }) => {
    const res = await anonApi.post('/logout');
    expect([200, 302, 401, 403]).toContain(res.status());
  });
});
