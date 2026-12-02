// Per-user config and state paths. The service identity is whoever starts it,
// so defaults follow that user's XDG directories, not /var/lib/cotfea.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { build } from 'esbuild';

const here = dirname(fileURLToPath(import.meta.url));

async function loadConfigModule() {
  const result = await build({
    entryPoints: [join(here, '..', 'src', 'config.ts')],
    bundle: true,
    platform: 'node',
    format: 'esm',
    target: 'node18',
    write: false,
    logLevel: 'silent',
  });
  const dir = mkdtempSync(join(tmpdir(), 'cotfea-config-test-'));
  const file = join(dir, 'bundle.mjs');
  const { writeFileSync } = await import('node:fs');
  writeFileSync(file, result.outputFiles[0].text);
  return {
    mod: await import(pathToFileURL(file).href),
    cleanup: () => rmSync(dir, { recursive: true, force: true }),
  };
}

const KEYS = [
  'HOME',
  'XDG_CONFIG_HOME',
  'XDG_STATE_HOME',
  'COTFEA_CONFIG',
  'COTFEA_DATA_DIR',
  'CONFIGURATION_DIRECTORY',
  'STATE_DIRECTORY',
];

function saveEnv() {
  const saved = {};
  for (const key of KEYS) saved[key] = process.env[key];
  return saved;
}

function restoreEnv(saved) {
  for (const key of KEYS) {
    if (saved[key] === undefined) delete process.env[key];
    else process.env[key] = saved[key];
  }
}

test('config defaults follow the starting user XDG directories', async () => {
  const { mod, cleanup } = await loadConfigModule();
  const saved = saveEnv();
  const home = mkdtempSync(join(tmpdir(), 'cotfea-home-'));
  try {
    process.env.HOME = home;
    delete process.env.XDG_CONFIG_HOME;
    delete process.env.XDG_STATE_HOME;
    delete process.env.COTFEA_CONFIG;
    delete process.env.COTFEA_DATA_DIR;
    delete process.env.CONFIGURATION_DIRECTORY;
    delete process.env.STATE_DIRECTORY;

    assert.equal(mod.userConfigDir(), join(home, '.config', 'cotfea'));
    assert.equal(mod.userStateDir(), join(home, '.local', 'state', 'cotfea'));
    assert.equal(mod.DEFAULT_CONFIG.host, '127.0.0.1');
    assert.equal(mod.DEFAULT_CONFIG.port, 8081);
    assert.equal(mod.DEFAULT_CONFIG.terminal.shell, 'bash');

    const created = mod.loadConfig();
    assert.equal(created.host, '127.0.0.1');
    assert.equal(created.port, 8081);
    assert.equal(created.terminal.shell, 'bash');
    assert.equal(created.dataDir, join(home, '.local', 'state', 'cotfea'));
    const written = JSON.parse(readFileSync(join(home, '.config', 'cotfea', 'config.json'), 'utf8'));
    assert.equal(written.host, '127.0.0.1');
    assert.equal(written.port, 8081);
    assert.equal(written.terminal.shell, 'bash');
    assert.equal(written.dataDir, undefined);

    process.env.XDG_CONFIG_HOME = join(home, 'cfg');
    process.env.XDG_STATE_HOME = join(home, 'state');
    delete process.env.COTFEA_CONFIG;
    const custom = mod.loadConfig();
    assert.equal(custom.dataDir, join(home, 'state', 'cotfea'));
    assert.equal(
      JSON.parse(readFileSync(join(home, 'cfg', 'cotfea', 'config.json'), 'utf8')).port,
      8081,
    );

    process.env.COTFEA_DATA_DIR = join(home, 'explicit-data');
    assert.equal(mod.loadConfig().dataDir, join(home, 'explicit-data'));

    process.env.STATE_DIRECTORY = `${join(home, 'systemd-state')}:${join(home, 'ignored')}`;
    delete process.env.COTFEA_DATA_DIR;
    assert.equal(mod.loadConfig().dataDir, join(home, 'systemd-state'));

    const missing = join(home, 'no-such-config.json');
    process.env.COTFEA_CONFIG = missing;
    delete process.env.STATE_DIRECTORY;
    const fallback = mod.loadConfig();
    assert.equal(fallback.host, '127.0.0.1');
    assert.equal(fallback.port, 8081);
    assert.equal(fallback.dataDir, join(home, 'state', 'cotfea'));
  } finally {
    restoreEnv(saved);
    rmSync(home, { recursive: true, force: true });
    cleanup();
  }
});
