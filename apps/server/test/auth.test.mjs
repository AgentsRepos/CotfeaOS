// API-contract unit tests against the Hono app's fetch handler (no listen,
// no external process). WebSocket upgrade behavior lives in ws.test.mjs.
//
// A TypeScript source is bundled to a temporary .mjs so `node --test` can
// import it without a TS loader. node-pty stays external: no WS connection is
// opened here, so the native addon is never loaded.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { build } from 'esbuild';

const here = dirname(fileURLToPath(import.meta.url));
const src = (rel) => join(here, '..', 'src', rel);

async function loadModule(rel) {
  const result = await build({
    entryPoints: [src(rel)],
    bundle: true,
    platform: 'node',
    format: 'esm',
    target: 'node18',
    write: false,
    logLevel: 'silent',
    external: ['node-pty', 'bufferutil', 'utf-8-validate'],
    banner: {
      js: [
        "import { createRequire as __cotfeaCreateRequire } from 'node:module';",
        'const require = __cotfeaCreateRequire(import.meta.url);',
      ].join('\n'),
    },
  });
  const dir = mkdtempSync(join(tmpdir(), 'cotfea-auth-test-'));
  const file = join(dir, 'bundle.mjs');
  writeFileSync(file, result.outputFiles[0].text);
  return {
    mod: await import(pathToFileURL(file).href),
    cleanup: () => rmSync(dir, { recursive: true, force: true }),
  };
}

const loaded = await loadModule('app.ts');
const { buildApp } = loaded.mod;
process.on('exit', loaded.cleanup);

/** Hono `app.request()` shaped like the old inject() assertions. */
async function inject(app, { method = 'GET', url, headers, payload }) {
  const reqHeaders = new Headers();
  if (headers) {
    for (const [key, value] of Object.entries(headers)) {
      if (value !== undefined && value !== null) reqHeaders.set(key, String(value));
    }
  }
  /** @type {string | undefined} */
  let body;
  if (payload !== undefined) {
    body = JSON.stringify(payload);
    if (!reqHeaders.has('content-type')) reqHeaders.set('content-type', 'application/json');
  }
  const res = await app.request(url, { method, headers: reqHeaders, body });
  const text = await res.text();
  /** @type {Record<string, string>} */
  const headerObj = {};
  res.headers.forEach((value, key) => {
    headerObj[key] = value;
  });
  return {
    statusCode: res.status,
    headers: headerObj,
    body: text,
    json() {
      return text.length > 0 ? JSON.parse(text) : undefined;
    },
  };
}

const tempDir = () => mkdtempSync(join(tmpdir(), 'cotfea-api-'));
const configFor = (dataDir) => ({
  host: '127.0.0.1',
  port: 8081,
  dataDir,
  terminal: { shell: 'bash' },
});

const BASE = '/api/_core/v1';
const ORIGIN = 'http://localhost:8080';
const EVIL = 'http://evil.example';
const PASSWORD = 'Str0ngPass!';

test('uninitialized window exposes exactly 3 public endpoints', async () => {
  const dataDir = tempDir();
  const app = await buildApp(configFor(dataDir));
  try {
    let res = await inject(app, { method: 'GET', url: `${BASE}/setup/status` });
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.json(), {
      ok: true,
      data: {
        initialized: false,
        serverVersion: '0.2.1',
        apiVersion: 'v1',
        minClientVersion: '0.2.1',
      },
    });

    res = await inject(app, { method: 'GET', url: `${BASE}/meta` });
    assert.equal(res.statusCode, 200);
    assert.equal(res.json().data.apiVersion, 'v1');
    assert.equal(res.json().data.minClientVersion, '0.2.1');
    assert.equal(res.json().data.terminal.auth, 'first-frame');
    assert.ok(!res.json().data.terminal.wsPath.includes('?'));

    // Everything else, including the WS Upgrade path, is rejected with no data.
    for (const url of [
      `${BASE}/auth/me`,
      `${BASE}/auth/logout`,
      `${BASE}/apps`,
      '/api/terminal/v1/ws',
    ]) {
      res = await inject(app, { method: 'GET', url });
      assert.ok(res.statusCode >= 400, url);
      assert.equal(res.json().ok, false);
      assert.equal(res.json().data, undefined);
    }

    res = await inject(app, {
      method: 'POST',
      url: `${BASE}/auth/login`,
      payload: { username: 'admin', password: 'whatever' },
    });
    assert.equal(res.statusCode, 409);
    assert.equal(res.json().error.code, 'NOT_INITIALIZED');

    // Preflight allows any Origin in this window, with Vary: Origin.
    res = await inject(app, {
      method: 'OPTIONS',
      url: `${BASE}/setup/status`,
      headers: { origin: EVIL },
    });
    assert.equal(res.statusCode, 204);
    assert.equal(res.headers['access-control-allow-methods'], 'GET, POST, OPTIONS');
    assert.equal(res.headers['access-control-allow-headers'], 'Authorization, Content-Type');
    assert.equal(res.headers['vary'], 'Origin');
  } finally {
    await app.close();
    rmSync(dataDir, { recursive: true, force: true });
  }
});

function unusedPid() {
  for (let pid = 1_000_000; pid < 1_002_000; pid++) {
    try {
      process.kill(pid, 0);
    } catch (err) {
      if (err && err.code === 'ESRCH') return pid;
    }
  }
  throw new Error('could not find an unused pid');
}

test('leftover init.lock does not report an unfinished setup as initialized', async () => {
  const dataDir = tempDir();
  writeFileSync(join(dataDir, 'init.lock'), `${unusedPid()}\n`);
  const app = await buildApp(configFor(dataDir));
  try {
    let res = await inject(app, { method: 'GET', url: `${BASE}/setup/status` });
    assert.equal(res.statusCode, 200);
    assert.equal(res.json().data.initialized, false);

    res = await inject(app, {
      method: 'POST',
      url: `${BASE}/setup/admin`,
      headers: { origin: ORIGIN },
      payload: { username: 'admin', password: PASSWORD },
    });
    assert.equal(res.statusCode, 200, res.body);
    assert.equal(res.json().ok, true);
    assert.equal(res.json().data.user.username, 'admin');

    res = await inject(app, { method: 'GET', url: `${BASE}/setup/status` });
    assert.equal(res.json().data.initialized, true);
  } finally {
    await app.close();
    rmSync(dataDir, { recursive: true, force: true });
  }
});

test('setup -> login -> me/apps -> logout, Origin lock and restart persistence', async () => {
  const dataDir = tempDir();
  const app = await buildApp(configFor(dataDir));
  try {
    const setup = (payload) =>
      inject(app, {
        method: 'POST',
        url: `${BASE}/setup/admin`,
        headers: { origin: ORIGIN },
        payload,
      });

    let res = await setup({ username: 'admin', password: 'weak' });
    assert.equal(res.statusCode, 422);
    assert.equal(res.json().error.code, 'WEAK_PASSWORD');

    res = await setup({ username: 'admin', password: '' });
    assert.equal(res.statusCode, 400);
    assert.equal(res.json().error.code, 'INVALID_BODY');

    res = await setup({ username: 'admin', password: PASSWORD });
    assert.equal(res.statusCode, 200);
    const body = res.json();
    assert.equal(body.ok, true);
    assert.equal(body.data.user.username, 'admin');
    assert.equal('passwordHash' in body.data.user, false);
    const firstToken = body.data.token;
    assert.match(firstToken, /^[0-9a-f]{64}$/);

    assert.ok(!readFileSync(join(dataDir, 'accounts.json'), 'utf8').includes(PASSWORD));
    assert.deepEqual(
      JSON.parse(readFileSync(join(dataDir, 'origins.json'), 'utf8')).origins,
      [ORIGIN],
      'first setup request Origin is the single locked whitelist entry',
    );

    // Replay / duplicate initialization -> 409.
    res = await setup({ username: 'admin2', password: PASSWORD });
    assert.equal(res.statusCode, 409);
    assert.equal(res.json().error.code, 'ALREADY_INITIALIZED');
    assert.equal(
      JSON.parse(readFileSync(join(dataDir, 'accounts.json'), 'utf8')).users.length,
      1,
      'still exactly one administrator',
    );

    // Non-whitelisted Origin is 403 for both API and preflight.
    res = await inject(app, {
      method: 'GET',
      url: `${BASE}/apps`,
      headers: { origin: EVIL, authorization: `Bearer ${firstToken}` },
    });
    assert.equal(res.statusCode, 403);
    assert.equal(res.json().error.code, 'ORIGIN_NOT_ALLOWED');
    res = await inject(app, {
      method: 'OPTIONS',
      url: `${BASE}/apps`,
      headers: { origin: EVIL },
    });
    assert.equal(res.statusCode, 403);

    // Wrong password and unknown username share one 401 wording.
    const login = (payload) =>
      inject(app, { method: 'POST', url: `${BASE}/auth/login`, payload });
    const wrong = await login({ username: 'admin', password: 'nope' });
    const ghost = await login({ username: 'ghost', password: 'nope' });
    assert.equal(wrong.statusCode, 401);
    assert.equal(ghost.statusCode, 401);
    assert.equal(wrong.json().error.code, 'BAD_CREDENTIALS');
    assert.deepEqual(wrong.json(), ghost.json(), 'identical error envelope');

    res = await login({ username: 'admin', password: PASSWORD });
    assert.equal(res.statusCode, 200);
    const token = res.json().data.token;

    res = await inject(app, {
      method: 'GET',
      url: `${BASE}/auth/me`,
      headers: { authorization: `Bearer ${token}` },
    });
    assert.equal(res.statusCode, 200);
    assert.equal(res.json().data.user.username, 'admin');
    res = await inject(app, { method: 'GET', url: `${BASE}/auth/me` });
    assert.equal(res.statusCode, 401);

    res = await inject(app, {
      method: 'GET',
      url: `${BASE}/apps`,
      headers: { authorization: `Bearer ${token}` },
    });
    assert.equal(res.statusCode, 200);
    const apps = res.json().data.apps;
    assert.equal(apps.filter((a) => a.status === 'active').length, 1, 'terminal active');
    assert.equal(apps.filter((a) => a.status === 'placeholder').length, 4, '4 placeholders');

    res = await inject(app, {
      method: 'POST',
      url: `${BASE}/auth/logout`,
      headers: { authorization: `Bearer ${token}` },
    });
    assert.equal(res.statusCode, 200);
    res = await inject(app, {
      method: 'GET',
      url: `${BASE}/auth/me`,
      headers: { authorization: `Bearer ${token}` },
    });
    assert.equal(res.statusCode, 401, 'logout deletes the fingerprint');

    // The setup-issued token is still valid after a server restart.
    const restarted = await buildApp(configFor(dataDir));
    try {
      res = await inject(restarted, {
        method: 'GET',
        url: `${BASE}/auth/me`,
        headers: { authorization: `Bearer ${firstToken}` },
      });
      assert.equal(res.statusCode, 200);
    } finally {
      await restarted.close();
    }
  } finally {
    await app.close();
    rmSync(dataDir, { recursive: true, force: true });
  }
});

test('auth helpers, error semantics and public whitelist constants', async () => {
  const auth = await loadModule('plugins/auth.ts');
  const schema = await loadModule('schemas/index.ts');
  const cfg = await loadModule('config.ts');
  try {
    assert.equal(auth.mod.extractBearer('Bearer abc.def'), 'abc.def');
    assert.equal(auth.mod.extractBearer('bearer abc'), 'abc');
    assert.equal(auth.mod.extractBearer('Basic abc'), undefined);
    assert.equal(auth.mod.extractBearer(undefined), undefined);

    assert.deepEqual(schema.mod.parseCredentials({ username: '  admin ', password: 'x' }), {
      username: 'admin',
      password: 'x',
    });
    assert.equal(schema.mod.parseCredentials({ username: '', password: 'x' }), null);
    assert.equal(schema.mod.parseCredentials(null), null);
    assert.equal(schema.mod.isStrongPassword('1234567'), false);
    assert.equal(schema.mod.isStrongPassword('12345678'), true);

    // 401 / 403 / 409 / 400 / 422 semantics.
    assert.equal(new schema.mod.ApiError('UNAUTHORIZED').status, 401);
    assert.equal(new schema.mod.ApiError('BAD_CREDENTIALS').status, 401);
    assert.equal(new schema.mod.ApiError('ORIGIN_NOT_ALLOWED').status, 403);
    assert.equal(new schema.mod.ApiError('FORBIDDEN').status, 403);
    assert.equal(new schema.mod.ApiError('ALREADY_INITIALIZED').status, 409);
    assert.equal(new schema.mod.ApiError('NOT_INITIALIZED').status, 409);
    assert.equal(new schema.mod.ApiError('INVALID_BODY').status, 400);
    assert.equal(new schema.mod.ApiError('WEAK_PASSWORD').status, 422);

    // Exactly 3 public endpoints in the uninitialized window.
    assert.equal(cfg.mod.SETUP_PUBLIC_PATHS.size, 3);
    for (const p of ['/api/_core/v1/setup/status', '/api/_core/v1/setup/admin', '/api/_core/v1/meta']) {
      assert.equal(cfg.mod.SETUP_PUBLIC_PATHS.has(p), true, p);
    }

    // No ticket / session endpoint / query credentials, loopback default.
    assert.equal(cfg.mod.PATHS.terminalWs, '/api/terminal/v1/ws');
    assert.equal(cfg.mod.PATHS.terminalWs.includes('?'), false);
    assert.equal('session' in cfg.mod.PATHS, false);
    assert.equal(cfg.mod.DEFAULT_CONFIG.host, '127.0.0.1');
    assert.equal(cfg.mod.DEFAULT_CONFIG.port, 8081);
    assert.equal(cfg.mod.DEFAULT_CONFIG.terminal.shell, 'bash');
  } finally {
    auth.cleanup();
    schema.cleanup();
    cfg.cleanup();
  }
});
