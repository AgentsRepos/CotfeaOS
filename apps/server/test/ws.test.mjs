// WebSocket upgrade tests. The HTTP suite never listens; this one does, so the
// Node `ws` upgrade path (including the CORS middleware that must NOT mutate
// headers during the handshake) is actually exercised.
//
// node-pty stays external and is never imported: a successful first-frame auth
// still fails in resolvePtyAddon() because this host has no prebuilt pty.node.
// That is the point — the socket must report the ABI error and must not emit
// shell output.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { build } from 'esbuild';
import WebSocket from 'ws';

const here = dirname(fileURLToPath(import.meta.url));
const src = (rel) => join(here, '..', 'src', rel);

async function loadApp() {
  const result = await build({
    entryPoints: [src('app.ts')],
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
  const dir = mkdtempSync(join(tmpdir(), 'cotfea-ws-test-'));
  const file = join(dir, 'bundle.mjs');
  writeFileSync(file, result.outputFiles[0].text);
  return {
    mod: await import(pathToFileURL(file).href),
    cleanup: () => rmSync(dir, { recursive: true, force: true }),
  };
}

const loaded = await loadApp();
const { buildApp } = loaded.mod;
process.on('exit', loaded.cleanup);

const BASE = '/api/_core/v1';
const ORIGIN = 'http://localhost:8080';
const EVIL = 'http://evil.example';
const PASSWORD = 'Str0ngPass!';
const WS_PATH = '/api/terminal/v1/ws';

function tempDir() {
  return mkdtempSync(join(tmpdir(), 'cotfea-ws-'));
}

/** Upgrade that the server rejects before 101. Resolves to the HTTP status. */
function rejectedUpgrade(url, origin) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url, { headers: { Origin: origin } });
    const timer = setTimeout(() => {
      ws.terminate();
      reject(new Error(`upgrade timed out for ${origin}`));
    }, 5000);
    ws.on('unexpected-response', (_req, res) => {
      clearTimeout(timer);
      const status = res.statusCode ?? 0;
      res.resume();
      ws.terminate();
      resolve(status);
    });
    ws.on('upgrade', () => {
      clearTimeout(timer);
      ws.terminate();
      reject(new Error('server completed the WebSocket handshake'));
    });
    ws.on('error', () => {
      // unexpected-response also emits error; the status handler settles it.
    });
  });
}

function withTimeout(promise, ms, label) {
  return Promise.race([
    promise,
    new Promise((_, reject) => {
      setTimeout(() => reject(new Error(label)), ms);
    }),
  ]);
}

function openSocket(url, origin) {
  const ws = new WebSocket(url, { headers: { Origin: origin } });
  /** @type {Array<Record<string, unknown>>} */
  const messages = [];
  /** @type {Array<(frame: Record<string, unknown>) => void>} */
  const waiters = [];
  ws.on('error', () => {
    // Close and unexpected-response settle the promises below. An error after
    // open must not become an unhandled rejection.
  });
  ws.on('message', (data) => {
    const frame = JSON.parse(data.toString());
    const waiter = waiters.shift();
    if (waiter) waiter(frame);
    else messages.push(frame);
  });
  const nextMessage = () => {
    const queued = messages.shift();
    if (queued) return Promise.resolve(queued);
    return new Promise((resolve) => {
      waiters.push(resolve);
    });
  };
  const closed = new Promise((resolve) => {
    ws.on('close', (code) => resolve(code));
  });
  const opened = new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.terminate();
      reject(new Error('open timed out'));
    }, 5000);
    ws.once('open', () => {
      clearTimeout(timer);
      resolve(undefined);
    });
    ws.once('unexpected-response', (_req, res) => {
      clearTimeout(timer);
      res.resume();
      reject(new Error(`handshake rejected with HTTP ${res.statusCode}`));
    });
  });
  return { ws, opened, closed, nextMessage, messages };
}

test('websocket handshake rejects bad origins and authenticates on the first frame', async () => {
  const dataDir = tempDir();
  const app = await buildApp({
    host: '127.0.0.1',
    port: 0,
    dataDir,
    terminal: { shell: 'bash' },
  });
  const info = await app.listen('127.0.0.1', 0);
  const url = `ws://127.0.0.1:${info.port}${WS_PATH}`;
  assert.equal(url.includes('?'), false, 'token must not travel in the URL');
  try {
    // Uninitialized: the auth gate rejects the upgrade. No 101, no shell.
    const uninitialized = await rejectedUpgrade(url, ORIGIN);
    assert.ok(uninitialized >= 400 && uninitialized < 500, `status ${uninitialized}`);

    const setupRes = await app.request(`${BASE}/setup/admin`, {
      method: 'POST',
      headers: { origin: ORIGIN, 'content-type': 'application/json' },
      body: JSON.stringify({ username: 'admin', password: PASSWORD }),
    });
    assert.equal(setupRes.status, 200);
    const token = (await setupRes.json()).data.token;
    assert.match(token, /^[0-9a-f]{64}$/);

    // Locked whitelist: a different Origin is 403 and must not upgrade.
    // This is the header-mutation hazard: CORS runs on the same route as
    // upgradeWebSocket and must not touch the 101 response.
    assert.equal(await rejectedUpgrade(url, EVIL), 403);

    const bad = openSocket(url, ORIGIN);
    await bad.opened;
    bad.ws.send(JSON.stringify({ type: 'auth', token: 'not-a-session', cols: 80, rows: 24 }));
    assert.equal(await withTimeout(bad.closed, 5000, 'bad-auth close timed out'), 1008);
    // No application frame at all on auth failure (no error, no shell output).
    assert.equal(bad.messages.length, 0);

    const good = openSocket(url, ORIGIN);
    await good.opened;
    good.ws.send(
      JSON.stringify({ type: 'auth', token, serverId: 'local', cols: 40, rows: 12 }),
    );
    const frame = await withTimeout(good.nextMessage(), 5000, 'pty error frame timed out');
    assert.equal(frame.type, 'error');
    assert.equal(typeof frame.message, 'string');
    assert.match(String(frame.message), /node-pty|ABI|addon/);
    assert.notEqual(frame.type, 'output');
    assert.doesNotMatch(String(frame.message), /bash-|cotfea@|whoami|COTFEA_/);
    assert.equal(await withTimeout(good.closed, 5000, 'pty-unavailable close timed out'), 1011);
  } finally {
    await app.close();
    rmSync(dataDir, { recursive: true, force: true });
  }
});
