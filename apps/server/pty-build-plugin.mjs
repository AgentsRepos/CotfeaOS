// Shared esbuild pieces for the server bundle and its regression test.
//
// node-pty 1.1.0 resolves pty.node with a dynamic require() in lib/utils.js,
// so an onResolve filter for a static *.node path never sees it. Redirect that
// module to the runtime loader below instead. This keeps node-pty's own JS API
// while making every native addon lookup use the ABI directories shipped in
// the deb: /usr/lib/cotfea-server/pty/<abi>-linux-<arch>/pty.node.
//
// Keep the ABI/arch lists in sync with resolvePtyAddon() in src/terminal/ws.ts.
// Supported ABIs: Node 18/20/22/26 -> 108/115/127/147.
// Debian names addons amd64/arm64, while Node reports x64/arm64.

export const PTY_ADDON_ROOT = '/usr/lib/cotfea-server/pty';

export const PTY_UTILS_SHIM = `
const { existsSync } = require('node:fs');
const { join } = require('node:path');
const ADDON_ROOT = '${PTY_ADDON_ROOT}';
const SUPPORTED_ABIS = ['108', '115', '127', '147'];

function archNames() {
  return process.arch === 'x64' ? ['amd64', 'x64'] : [process.arch];
}

function assign(target) {
  for (let i = 1; i < arguments.length; i++) {
    const source = arguments[i];
    if (!source) continue;
    for (const key of Object.keys(source)) target[key] = source[key];
  }
  return target;
}

function loadNativeModule(name) {
  if (name !== 'pty') {
    throw new Error('[cotfea-server] unsupported native module: ' + name +
      '; only the ABI-selected pty addon is bundled');
  }
  const abi = process.versions.modules;
  if (!SUPPORTED_ABIS.includes(abi)) {
    throw new Error('[cotfea-server] no node-pty native addon for Node ABI ' + abi +
      ' (' + process.arch + '). This package ships prebuilt addons for ' +
      'ABI 108/115/127/147 (Node 18/20/22/26); nothing is compiled on this host.');
  }
  const tried = [];
  for (const archName of archNames()) {
    const dir = join(ADDON_ROOT, abi + '-linux-' + archName);
    const addon = join(dir, name + '.node');
    tried.push(addon);
    if (!existsSync(addon)) continue;
    return { dir, module: require(addon) };
  }
  throw new Error('[cotfea-server] no node-pty native addon for Node ABI ' + abi +
    ' on ' + process.arch + '; tried: ' + tried.join(', ') +
    '. Install the matching cotfea-server package; addons are prebuilt in CI ' +
    'and are never compiled on this host.');
}

Object.defineProperty(exports, '__esModule', { value: true });
exports.assign = assign;
exports.loadNativeModule = loadNativeModule;
`;

export const ptyAbiPlugin = {
  name: 'cotfea-pty-abi',
  setup(builder) {
    builder.onResolve({ filter: /^\.\/utils(?:\.js)?$/ }, (args) => {
      const importer = args.importer.replace(/\\/g, '/');
      if (!importer.includes('/node-pty/lib/')) return;
      return { path: 'cotfea-pty-utils', namespace: 'cotfea-pty-native' };
    });
    builder.onLoad({ filter: /.*/, namespace: 'cotfea-pty-native' }, () => ({
      contents: PTY_UTILS_SHIM,
      loader: 'js',
    }));
  },
};

// node-pty's UnixTerminal computes helperPath from __dirname. The published
// bundle is ESM, where __dirname does not exist unless the banner defines it.
export const serverBanner = {
  js: [
    "import { createRequire as __cotfeaCreateRequire } from 'node:module';",
    "import { fileURLToPath as __cotfeaFileURLToPath } from 'node:url';",
    "import { dirname as __cotfeaDirname } from 'node:path';",
    'const require = __cotfeaCreateRequire(import.meta.url);',
    'const __dirname = __cotfeaDirname(__cotfeaFileURLToPath(import.meta.url));',
  ].join('\n'),
};
