// esbuild build for the CotfeaOS API server.
//
// Output is a single ESM file: dist/server.mjs. Node is an EXTERNAL runtime
// dependency (`Depends: nodejs (>= 18)`); this build never vendors Node and
// never pins a specific Node release.
//
// node-pty is NOT based on N-API: its JS layer requires a `pty.node` native
// addon whose ABI is bound to process.versions.modules. CI prebuilds one
// addon per (Node major x arch) and the deb installs them under
//   /usr/lib/cotfea-server/pty/<abi>-linux-<arch>/pty.node
// so this plugin rewrites that require into a runtime, ABI-selected lazy load.
// Missing/unsupported ABI throws an explicit error; nothing is compiled on
// the target host.
//
// Arch naming: the deb / CI use Debian names (amd64/arm64) while Node's
// process.arch reports x64/arm64. Both are probed, Debian name first. Keep
// this list in sync with ptyArchNames() in src/terminal/ws.ts.

import { build } from 'esbuild';
import { copyFileSync } from 'node:fs';

const PTY_ADDON_SHIM = `
const { existsSync } = require('node:fs');
let _native;
function _load() {
  if (_native) return _native;
  const abi = process.versions.modules;
  const archNames = process.arch === 'x64' ? ['amd64', 'x64'] : [process.arch];
  const tried = [];
  let addon;
  for (const name of archNames) {
    const candidate = '/usr/lib/cotfea-server/pty/' + abi + '-linux-' + name + '/pty.node';
    tried.push(candidate);
    if (existsSync(candidate)) { addon = candidate; break; }
  }
  if (!addon) {
    throw new Error('[cotfea-server] no node-pty native addon for Node ABI ' + abi +
      ' on ' + process.arch + '; tried: ' + tried.join(', ') +
      '. This package ships prebuilt addons for Node ABI 108/115/127 (Node 18/20/22); ' +
      'native addons are built in CI and are never compiled on the target host.');
  }
  _native = require(addon);
  return _native;
}
module.exports = new Proxy({}, {
  get(_target, prop) { return Reflect.get(_load(), prop); },
  has(_target, prop) { return Reflect.has(_load(), prop); },
});
`;

const ptyAbiPlugin = {
  name: 'cotfea-pty-abi',
  setup(builder) {
    builder.onResolve({ filter: /pty\.node$/ }, (args) => ({
      path: args.path,
      namespace: 'cotfea-pty-native',
    }));
    builder.onLoad({ filter: /.*/, namespace: 'cotfea-pty-native' }, () => ({
      contents: PTY_ADDON_SHIM,
      loader: 'js',
    }));
  },
};

await build({
  entryPoints: ['src/index.ts'],
  outfile: 'dist/server.mjs',
  bundle: true,
  platform: 'node',
  format: 'esm',
  target: 'node18',
  logLevel: 'info',
  sourcemap: false,
  external: [
    // ws optional native accelerators; loaded via try/catch inside ws.
    'bufferutil',
    'utf-8-validate',
  ],
  plugins: [ptyAbiPlugin],
  banner: {
    js: [
      "import { createRequire as __cotfeaCreateRequire } from 'node:module';",
      'const require = __cotfeaCreateRequire(import.meta.url);',
    ].join('\n'),
  },
});

// Primary artifact is dist/server.mjs (per the Phase 3 server spec). Some
// packaging scripts and decisions.md §3 refer to the same bundle as index.mjs,
// so emit a byte-identical alias: either name resolves to the single bundle,
// and no second build / second dependency tree is introduced.
copyFileSync('dist/server.mjs', 'dist/index.mjs');
