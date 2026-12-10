// Regression coverage for the published server bundle's native PTY loader.
// node-pty 1.1.0 calls require(dir + "/" + name + ".node") at runtime, so the
// fix must survive bundling. These tests both inspect dist/server.mjs and
// import a bundle built with the exact same esbuild plugin that build.mjs uses.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { build } from 'esbuild';
import { PTY_ADDON_ROOT, ptyAbiPlugin, serverBanner } from '../pty-build-plugin.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const serverDir = join(here, '..');
const ABIS = ['108', '115', '127', '147']; // Node 18 / 20 / 22 / 26

test('published server.mjs resolves node-pty through the ABI addon root', () => {
  execFileSync(process.execPath, ['build.mjs'], { cwd: serverDir, stdio: 'pipe' });
  const source = readFileSync(join(serverDir, 'dist', 'server.mjs'), 'utf8');

  assert.doesNotMatch(source, /prebuilds\//);
  assert.match(source, /(?:var|const) ADDON_ROOT = "\/usr\/lib\/cotfea-server\/pty"/);
  assert.match(source, /SUPPORTED_ABIS\d* = \["108", "115", "127", "147"\]/);
  assert.match(source, /archName of archNames\(\)/);
  assert.match(source, /const dir = join\w*\(ADDON_ROOT, abi \+ "-linux-" \+ archName\)/);
  assert.match(source, /module: (?:__require|require)\(addon\)/);
  // UnixTerminal computes helperPath from __dirname when the native module loads.
  assert.match(source, /const __dirname = __cotfeaDirname\(__cotfeaFileURLToPath\(import\.meta\.url\)\)/);
});

test('bundled node-pty loads pty.node from the Debian ABI/arch directory', async () => {
  const work = mkdtempSync(join(tmpdir(), 'cotfea-pty-abi-'));
  const require = createRequire(import.meta.url);
  const Module = require('node:module');
  const originalNodeLoader = Module._extensions['.node'];
  const originalAbi = Object.getOwnPropertyDescriptor(process.versions, 'modules');
  const root = join(work, 'pty');
  const archNames = process.arch === 'x64' ? ['amd64', 'x64'] : [process.arch];
  const loaded = [];

  // A real .node binary is ABI-specific; stub only the final extension handler
  // so the test observes the path chosen by the bundled loader.
  Module._extensions['.node'] = (mod, filename) => {
    mod.exports = { loadedFrom: filename };
    loaded.push(filename);
  };

  try {
    for (const abi of ABIS) {
      for (const archName of archNames) {
        const dir = join(root, `${abi}-linux-${archName}`);
        mkdirSync(dir, { recursive: true });
        writeFileSync(join(dir, 'pty.node'), '');
      }
    }

    const result = await build({
      stdin: {
        contents: "import * as pty from 'node-pty'; export const native = pty.native;",
        resolveDir: serverDir,
        sourcefile: 'pty-probe.ts',
        loader: 'ts',
      },
      bundle: true,
      platform: 'node',
      format: 'esm',
      target: 'node18',
      write: false,
      logLevel: 'silent',
      external: ['bufferutil', 'utf-8-validate'],
      plugins: [ptyAbiPlugin],
      banner: serverBanner,
    });
    const source = result.outputFiles[0].text;
    const patched = source
      .replace(`'${PTY_ADDON_ROOT}'`, JSON.stringify(root))
      .replace(`"${PTY_ADDON_ROOT}"`, JSON.stringify(root));
    assert.notEqual(patched, source, 'bundled loader must contain the fixed addon root');

    const bundleFile = join(work, 'probe.mjs');
    writeFileSync(bundleFile, patched);
    const bundleUrl = pathToFileURL(bundleFile).href;

    for (const abi of ABIS) {
      Object.defineProperty(process.versions, 'modules', {
        value: abi,
        configurable: true,
        enumerable: true,
      });
      const mod = await import(`${bundleUrl}?abi=${abi}`);
      const expected = join(root, `${abi}-linux-${archNames[0]}`, 'pty.node');
      assert.equal(mod.native.loadedFrom, expected);
    }

    // Node reports x64 while Debian packages the same binaries as amd64.
    // When only the Node-style directory exists, the loader must still find it.
    if (process.arch === 'x64') {
      rmSync(join(root, '127-linux-amd64'), { recursive: true, force: true });
      Object.defineProperty(process.versions, 'modules', {
        value: '127',
        configurable: true,
        enumerable: true,
      });
      const fallback = await import(`${bundleUrl}?arch=x64`);
      assert.equal(fallback.native.loadedFrom, join(root, '127-linux-x64', 'pty.node'));
    }

    assert.ok(loaded.length > 0, 'the bundled loader must actually require a pty.node');
  } finally {
    Module._extensions['.node'] = originalNodeLoader;
    if (originalAbi) Object.defineProperty(process.versions, 'modules', originalAbi);
    rmSync(work, { recursive: true, force: true });
  }
});
