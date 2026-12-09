// Copyright 2026 uds-takserver authors
// SPDX-License-Identifier: GPL-3.0-only

import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { serverConf } from '../.github/container-and-chart/cloudtak/basemap.mjs';
import { transformNginxConf } from '../.github/container-and-chart/cloudtak/render-nginx-conf.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const CLOUDTAK_DIR = path.resolve(HERE, '..', '.github', 'container-and-chart', 'cloudtak');
const SSO_CONF = fs.readFileSync(path.join(CLOUDTAK_DIR, 'nginx-sso.conf'), 'utf8');
const SSO_HEAD_CONF = fs.readFileSync(path.join(CLOUDTAK_DIR, 'nginx-sso-head.conf'), 'utf8');

const SAMPLE_NGINX_CONF = [
    'user nginx;',
    'worker_processes auto;',
    'pid /run/nginx.pid;',
    'error_log /var/log/nginx/error.log notice;',
    '',
    'http {',
    '    access_log /var/log/nginx/access.log main;',
    '    server_tokens off;',
    '',
    '    server {',
    '        listen 5000;',
    '        listen [::]:5000;',
    '        location ~ ^/api {',
    '            proxy_pass http://127.0.0.1:4999;',
    '        }',
    '    }',
    '}',
    '',
].join('\n');

test('base transform drops user and moves pid, logs, and temp paths under nginxDir', () => {
    const out = transformNginxConf(SAMPLE_NGINX_CONF, { nginxDir: '/tmp/nginx' });
    assert.ok(!/^user /m.test(out));
    assert.ok(out.includes('pid /tmp/nginx/nginx.pid;\n'));
    assert.ok(out.includes('error_log /dev/stderr warn;\n'));
    assert.ok(out.includes(
        '    log_format uds_access \'$remote_addr [$time_local] "$request_method $uri $server_protocol" $status $body_bytes_sent\';\n'
        + '    access_log /dev/stdout uds_access;\n'
        + '    client_body_temp_path /tmp/nginx/client_body;\n'
        + '    proxy_temp_path /tmp/nginx/proxy;\n'
        + '    fastcgi_temp_path /tmp/nginx/fastcgi;\n'
        + '    uwsgi_temp_path /tmp/nginx/uwsgi;\n'
        + '    scgi_temp_path /tmp/nginx/scgi;\n'
    ));
    assert.ok(out.includes('        listen [::]:5000;\n'));
});

test('stdout access logs use only query-free request metadata', () => {
    const input = SAMPLE_NGINX_CONF.replace(
        '    access_log /var/log/nginx/access.log main;',
        '\taccess_log\t/var/log/nginx/access.log main;',
    );
    const out = transformNginxConf(input, { nginxDir: '/tmp/nginx' });
    const format = out.match(/^\s*log_format uds_access .+;$/m)?.[0];
    assert.ok(format);
    assert.deepEqual(
        [...format.matchAll(/\$[A-Za-z0-9_]+/g)].map(([variable]) => variable),
        ['$remote_addr', '$time_local', '$request_method', '$uri', '$server_protocol', '$status', '$body_bytes_sent'],
    );
    assert.ok(out.includes('access_log /dev/stdout uds_access;'));
    assert.ok(!out.includes('access_log /dev/stdout main;'));
});

test('basemap token and authentication locations disable access logging', () => {
    const out = serverConf({
        minzoom: 0,
        maxzoom: 19,
        upstream: 'https://tile.example/{z}/{x}/{y}.png',
        protocol: 'https:',
        hostname: 'tile.example',
        host: 'tile.example',
        caFile: '/etc/ssl/certs/ca-certificates.crt',
        userAgent: 'CloudTAK/test',
        burst: '200',
    }, '/tmp/nginx/basemap');
    const tile = out.slice(out.indexOf('location ~ "^/uds-basemap/tiles/'), out.indexOf('location = /_uds_basemap_auth'));
    const auth = out.slice(out.indexOf('location = /_uds_basemap_auth'));

    assert.ok(tile.includes('access_log off;'));
    assert.ok(tile.includes('auth_request /_uds_basemap_auth;'));
    // nginx writes a rate-limit refusal, with the request line and its ?token=, to the
    // error log at this level; it must stay below the threshold set in render-nginx-conf.mjs.
    assert.ok(tile.includes('limit_req_status 429;'));
    assert.ok(tile.includes('limit_req_log_level notice;'));
    assert.ok(auth.includes('access_log off;'));
    assert.ok(auth.includes('proxy_set_header Authorization "Bearer $uds_basemap_token";'));
    assert.equal((out.match(/access_log off;/g) || []).length, 2);
});

test('oidcEnabled injects SSO location before ^/api and sub_filter after server_tokens off', () => {
    const out = transformNginxConf(SAMPLE_NGINX_CONF, {
        oidcEnabled: true,
        ssoConf: SSO_CONF,
        ssoHeadConf: SSO_HEAD_CONF,
    });
    const ssoIdx = out.indexOf('location ^~ /api/login/oidc');
    const apiIdx = out.indexOf('location ~ ^/api');
    assert.ok(ssoIdx !== -1 && apiIdx !== -1 && ssoIdx < apiIdx);

    const tokensIdx = out.indexOf('    server_tokens off;\n');
    const headIdx = out.indexOf("sub_filter '</head>'");
    assert.ok(tokensIdx !== -1 && headIdx > tokensIdx);

    assert.throws(
        () => transformNginxConf('http {\n    access_log /var/log/nginx/access.log main;\n}\n', {
            oidcEnabled: true,
            ssoConf: SSO_CONF,
            ssoHeadConf: SSO_HEAD_CONF,
        }),
        /missing SSO location/,
    );
});

test('basemapEnabled injects basemap server block before ^/api and http block after scgi_temp_path', () => {
    const basemapServer = [
        '        location ^~ /uds-basemap/ {',
        '            proxy_pass https://tile.example/;',
        '        }',
        '',
    ].join('\n');
    const basemapHttp = '    proxy_cache_path /tmp/nginx/basemap/cache keys_zone=uds_basemap:10m;\n';

    const out = transformNginxConf(SAMPLE_NGINX_CONF, {
        basemapEnabled: true,
        basemapServerConf: basemapServer,
        basemapHttpConf: basemapHttp,
    });
    const mapIdx = out.indexOf('location ^~ /uds-basemap/');
    const apiIdx = out.indexOf('location ~ ^/api');
    assert.ok(mapIdx !== -1 && apiIdx !== -1 && mapIdx < apiIdx);

    const scgiIdx = out.indexOf('scgi_temp_path /tmp/nginx/scgi;\n');
    const cacheIdx = out.indexOf('proxy_cache_path /tmp/nginx/basemap/cache');
    assert.ok(scgiIdx !== -1 && cacheIdx > scgiIdx);

    assert.throws(
        () => transformNginxConf('http {\n    access_log /var/log/nginx/access.log main;\n}\n', {
            basemapEnabled: true,
            basemapServerConf: basemapServer,
            basemapHttpConf: basemapHttp,
        }),
        /missing basemap location/,
    );
});

test('hasIpv6 false strips IPv6 listen directives while preserving IPv4 listen directives', () => {
    const withoutV6 = transformNginxConf(SAMPLE_NGINX_CONF, { hasIpv6: false });
    assert.ok(!withoutV6.includes('listen [::]:5000'));
    assert.ok(withoutV6.includes('        listen 5000;\n'));

    const withV6 = transformNginxConf(SAMPLE_NGINX_CONF, { hasIpv6: true });
    assert.ok(withV6.includes('        listen [::]:5000;\n'));
    assert.ok(withV6.includes('        listen 5000;\n'));
});

test('combined SSO, basemap, and IPv6 disabled preserves both injections and valid structure', () => {
    const basemapServer = '        location ^~ /uds-basemap/ {\n            proxy_pass https://tile.example/;\n        }\n';
    const basemapHttp = '    proxy_cache_path /tmp/nginx/basemap/cache keys_zone=uds_basemap:10m;\n';
    const out = transformNginxConf(SAMPLE_NGINX_CONF, {
        oidcEnabled: true,
        ssoConf: SSO_CONF,
        ssoHeadConf: SSO_HEAD_CONF,
        basemapEnabled: true,
        basemapServerConf: basemapServer,
        basemapHttpConf: basemapHttp,
        hasIpv6: false,
    });

    assert.ok(!/^user /m.test(out));
    assert.ok(!out.includes('listen [::]:5000'));
    assert.ok(out.includes('location ^~ /api/login/oidc'));
    assert.ok(out.includes('location ^~ /uds-basemap/'));
    assert.ok(out.indexOf('location ^~ /api/login/oidc') < out.indexOf('location ^~ /uds-basemap/'));
    assert.ok(out.indexOf('location ^~ /uds-basemap/') < out.indexOf('location ~ ^/api'));
    assert.ok(out.includes('proxy_cache_path /tmp/nginx/basemap/cache'));
    assert.ok(out.includes("sub_filter '</head>'"));
});
