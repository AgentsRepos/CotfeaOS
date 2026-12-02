// Pure data-layer unit tests. Only written here, never executed on this host
// (no external processes available); CI runs `npm test`.
//
// The helpers bundle a TypeScript source into a temporary .mjs file with
// esbuild so `node --test` can import it without a TS loader.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs';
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
  });
  const dir = mkdtempSync(join(tmpdir(), 'cotfea-store-test-'));
  const file = join(dir, 'bundle.mjs');
  writeFileSync(file, result.outputFiles[0].text);
  return {
    mod: await import(pathToFileURL(file).href),
    cleanup: () => rmSync(dir, { recursive: true, force: true }),
  };
}

const tempDir = () => mkdtempSync(join(tmpdir(), 'cotfea-data-'));

test('scrypt hash format, verification and timing-flatten pass', async () => {
  const { mod, cleanup } = await loadModule('db/crypto.ts');
  try {
    const hash = mod.hashPassword('correct horse battery staple');
    const parts = hash.split('$');
    assert.equal(parts.length, 3);
    assert.equal(parts[0], 'scrypt');
    assert.equal(Buffer.from(parts[1], 'hex').length, 16, '16B salt');
    assert.equal(Buffer.from(parts[2], 'hex').length, 64, 'derived key');
    assert.ok(!hash.includes('correct horse battery staple'), 'no plaintext in hash');

    assert.equal(mod.verifyPassword('correct horse battery staple', hash), true);
    assert.equal(mod.verifyPassword('wrong password', hash), false);
    assert.equal(mod.verifyPassword('x', 'plain'), false);
    assert.equal(mod.verifyPassword('x', 'scrypt$00$zz'), false);

    // Unknown-account branch spends one equivalent scrypt pass (AC-6).
    assert.doesNotThrow(() => mod.consumePasswordTiming('anything'));
  } finally {
    cleanup();
  }
});

test('tokens are 32 random bytes; only the SHA-256 fingerprint is stored', async () => {
  const { mod, cleanup } = await loadModule('db/crypto.ts');
  try {
    const a = mod.generateToken();
    const b = mod.generateToken();
    assert.match(a, /^[0-9a-f]{64}$/);
    assert.notEqual(a, b);

    const fp = mod.tokenFingerprint(a);
    assert.match(fp, /^[0-9a-f]{64}$/);
    assert.notEqual(fp, a, 'fingerprint is not the plaintext token');
    assert.equal(mod.tokenFingerprint(a), fp);
  } finally {
    cleanup();
  }
});

test('account store: atomic JSON, scrypt hash, restart-safe sessions', async () => {
  const store = await loadModule('db/store.ts');
  const crypto = await loadModule('db/crypto.ts');
  const dataDir = tempDir();
  try {
    const db = new store.mod.Store(dataDir);
    assert.equal(db.isInitialized(), false);
    assert.equal(db.isOriginAllowed('http://anything'), true, 'uninitialized window');

    const password = 'Str0ngPass!';
    const user = db.createAdmin('admin', crypto.mod.hashPassword(password));
    assert.equal(db.isInitialized(), true);

    const accountsRaw = readFileSync(join(dataDir, 'accounts.json'), 'utf8');
    assert.equal(statSync(join(dataDir, 'accounts.json')).mode & 0o777, 0o600);
    assert.ok(accountsRaw.includes('scrypt$'));
    assert.ok(!accountsRaw.includes(password), 'no plaintext password on disk');
    assert.equal(
      readdirSync(dataDir).filter((name) => name.includes('.tmp.')).length,
      0,
      'no leftover temp files after atomic rename',
    );

    // A fresh Store (simulates a service restart) still sees the account.
    const restarted = new store.mod.Store(dataDir);
    assert.equal(restarted.isInitialized(), true);
    assert.equal(restarted.findUserByUsername('admin')?.id, user.id);

    const token = crypto.mod.generateToken();
    const fp = crypto.mod.tokenFingerprint(token);
    restarted.addSession(fp, user.id);

    const sessionsRaw = readFileSync(join(dataDir, 'sessions.json'), 'utf8');
    assert.ok(!sessionsRaw.includes(token), 'plaintext token never persisted');
    assert.ok(sessionsRaw.includes(fp), 'only the fingerprint is persisted');

    assert.equal(restarted.resolveToken(fp)?.username, 'admin');
    assert.equal(restarted.resolveToken(crypto.mod.tokenFingerprint('other')), undefined);
    // Long-lived: still valid after another restart, no expiry/refresh.
    assert.equal(new store.mod.Store(dataDir).resolveToken(fp)?.username, 'admin');

    restarted.removeSession(fp);
    assert.equal(new store.mod.Store(dataDir).resolveToken(fp), undefined);
  } finally {
    store.cleanup();
    crypto.cleanup();
    rmSync(dataDir, { recursive: true, force: true });
  }
});

test('origin whitelist is registered once, locked and restart-safe', async () => {
  const { mod, cleanup } = await loadModule('db/store.ts');
  const dataDir = tempDir();
  try {
    const db = new mod.Store(dataDir);
    assert.equal(db.isOriginLocked(), false);
    assert.equal(db.isOriginAllowed('http://evil.example'), true);

    db.registerOrigin('https://nas.example');
    assert.equal(db.isOriginLocked(), true);
    assert.deepEqual(
      JSON.parse(readFileSync(join(dataDir, 'origins.json'), 'utf8')).origins,
      ['https://nas.example'],
      'exactly one whitelist entry',
    );
    assert.equal(db.isOriginAllowed('https://nas.example'), true);
    assert.equal(db.isOriginAllowed('http://evil.example'), false);
    assert.equal(db.isOriginAllowed(undefined), true, 'non-browser direct call');

    // Never auto-appends a second origin.
    db.registerOrigin('http://evil.example');
    assert.equal(db.isOriginAllowed('http://evil.example'), false);
    assert.deepEqual(new mod.Store(dataDir).readOrigins().origins, ['https://nas.example']);
  } finally {
    cleanup();
    rmSync(dataDir, { recursive: true, force: true });
  }
});

test('init.lock uses O_EXCL and is always released', async () => {
  const { mod, cleanup } = await loadModule('db/init-lock.ts');
  const dataDir = tempDir();
  try {
    const value = mod.withInitLock(dataDir, () => {
      assert.equal(existsSync(join(dataDir, 'init.lock')), true);
      // A concurrent second request cannot acquire the same lock.
      assert.throws(() => new mod.InitLock(dataDir).acquire(), mod.InitLockBusyError);
      return 42;
    });
    assert.equal(value, 42);
    assert.equal(existsSync(join(dataDir, 'init.lock')), false, 'released in finally');

    // Once released it is acquirable again.
    assert.equal(mod.withInitLock(dataDir, () => 'ok'), 'ok');

    // Also released when the body throws.
    assert.throws(() =>
      mod.withInitLock(dataDir, () => {
        throw new Error('boom');
      }), /boom/);
    assert.equal(existsSync(join(dataDir, 'init.lock')), false);
  } finally {
    cleanup();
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

test('leftover init.lock from a dead holder is reclaimed, a live pid is not', async () => {
  const { mod, cleanup } = await loadModule('db/init-lock.ts');
  const dataDir = tempDir();
  try {
    writeFileSync(join(dataDir, 'init.lock'), `${unusedPid()}\n`);
    assert.equal(mod.withInitLock(dataDir, () => 'reclaimed'), 'reclaimed');
    assert.equal(existsSync(join(dataDir, 'init.lock')), false, 'stale lock released after retry');

    // A live pid is a concurrent setup, even if this process does not hold the fd.
    writeFileSync(join(dataDir, 'init.lock'), `${process.pid}\n`);
    assert.throws(() => mod.withInitLock(dataDir, () => 'nope'), mod.InitLockBusyError);
    assert.equal(existsSync(join(dataDir, 'init.lock')), true, 'live lock is left in place');
    rmSync(join(dataDir, 'init.lock'));

    // Empty file: fresh means "pid not written yet"; old means the creator died.
    writeFileSync(join(dataDir, 'init.lock'), '');
    assert.throws(() => mod.withInitLock(dataDir, () => 'nope'), mod.InitLockBusyError);
    const old = new Date(Date.now() - 10_000);
    utimesSync(join(dataDir, 'init.lock'), old, old);
    assert.equal(mod.withInitLock(dataDir, () => 'reclaimed-empty'), 'reclaimed-empty');
    assert.equal(existsSync(join(dataDir, 'init.lock')), false);
  } finally {
    cleanup();
    rmSync(dataDir, { recursive: true, force: true });
  }
});
