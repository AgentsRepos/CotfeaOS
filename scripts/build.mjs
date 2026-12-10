#!/usr/bin/env node
/**
 * scripts/build.mjs —— 为「单个架构」构建两个 CotfeaOS .deb 安装包。
 *
 *   node scripts/build.mjs --arch amd64 [--version 0.2.1] [--node-abis 18,20,22,26]
 *
 * 流程（基线 v3.1 / delivery-plan.md §3.8）：
 *   pnpm install（有 pnpm-lock.yaml → --frozen-lockfile；骨架期无锁文件 → --no-frozen-lockfile 生成）
 *   pnpm -r build                      （apps/server、apps/client、apps/terminal 三工程）
 *   汇入预编译的 node-pty .node        （本架构 4 个 ABI 变体；amd64+arm64 矩阵共 8 份）
 *   组装 packaging/{server,client}/build 目录树
 *   dpkg-deb --build                   → 2 个 .deb
 *   tar -czf                          → 2 个 .tar.gz
 *   sha256sum                         → SHA256SUMS
 *
 * 关于 node-pty（裁决 23）：它不基于 N-API（仍用 NAN），ABI 随 Node 大版本变化。
 * CI 按 Node 18/20/22/26 × amd64/arm64 各编译一份，落到
 *   build/pty/<node_abi>-linux-<arch>/pty.node
 * 本脚本只做「拷贝」，把本架构的 4 份放进
 *   /usr/lib/cotfea-server/pty/<node_abi>-linux-<arch>/pty.node
 * 运行时由 server 按 process.versions.modules 选目录加载。
 * ⇒ 每 arch 仍只需 1 个 server .deb（内含 4 个 ABI 变体），
 *   release 保持「两包 × 两架构」= 4 个 .deb artifact；目标机绝不现场编译。
 *
 * 本机（Windows 开发环境）无法启动外部进程，本脚本只落盘、不实跑；
 * 实际执行与验证入口是 .github/workflows/ci.yml 与 release.yml。
 */
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

// process.versions.modules 的官方值（Node 大版本 -> ABI）。CI 编译时用
// `node -p process.versions.modules` 生成目录名，并校验与本表一致。
const NODE_ABI = Object.freeze({ 18: 108, 20: 115, 22: 127, 26: 147 });
const ARCHES = Object.freeze(['amd64', 'arm64']);

// 主产物为 apps/server/dist/server.mjs（esbuild 单文件 ESM bundle）；
// impl-server 同时输出字节级别名 dist/index.mjs，两者指向同一个 bundle。
const SERVER_BUNDLE_CANDIDATES = [
  'apps/server/dist/server.mjs',
  'apps/server/dist/index.mjs',
];

const cfg = {
  version: '',
  arch: '',
  abis: [],
  ptyDir: '',
  outDir: '',
  skipInstall: false,
  skipBuild: false,
};

const USAGE = `用法: node scripts/build.mjs --arch <amd64|arm64> [选项]

必填:
  --arch <amd64|arm64>        目标架构（每次只构建一个架构）

可选:
  --version <semver>          包版本，默认读根 package.json 的 version
                              （release 时可由 COTFEA_VERSION 环境变量注入）
  --node-abis <list>          逗号分隔的 Node 大版本，默认 18,20,22,26
  --pty-dir <dir>             预编译 .node 根目录，默认 <repo>/build/pty
                              预期布局 <dir>/<abi>-linux-<arch>/pty.node
  --out <dir>                 产物输出目录，默认 <repo>/dist
  --skip-install              跳过 pnpm install（CI 已装好依赖时用）
  --skip-build                跳过 pnpm -r build（CI 已构建三工程时用）
  -h, --help                  显示本帮助

产物（都含版本与 arch）:
  dist/cotfea-server_<version>_<arch>.deb
  dist/cotfea-client_<version>_<arch>.deb
  dist/cotfea-server_<version>_<arch>.tar.gz
  dist/cotfea-client_<version>_<arch>.tar.gz
  dist/SHA256SUMS
`;

function fail(msg) {
  console.error(`[build] 错误: ${msg}`);
  process.exit(1);
}
function log(msg) {
  console.log(`[build] ${msg}`);
}
function mustExist(p, hint) {
  if (!fs.existsSync(p)) fail(`缺少 ${p}${hint ? ` —— ${hint}` : ''}`);
}
function rel(p) {
  return path.relative(ROOT, p) || '.';
}

/** 同步执行外部命令；任一非 0 退出码立即阻断。仅由 CI 在 Linux 上调用。 */
function run(cmd, args, cwd = ROOT) {
  log(`> ${[cmd, ...args].join(' ')}   (cwd=${rel(cwd)})`);
  const r = spawnSync(cmd, args, { cwd, stdio: 'inherit', shell: false });
  if (r.error) fail(`无法启动 ${cmd}: ${r.error.message}（请确认 corepack enable 已执行）`);
  if (r.status !== 0) fail(`${cmd} 退出码 ${r.status}，构建中止`);
}

function parseArgs(argv) {
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '-h' || arg === '--help') {
      console.log(USAGE);
      process.exit(0);
    }
    if (arg === '--skip-install') { cfg.skipInstall = true; continue; }
    if (arg === '--skip-build') { cfg.skipBuild = true; continue; }

    if (!arg.startsWith('--')) fail(`无法识别的参数: ${arg}\n${USAGE}`);
    let key = arg;
    let val;
    const eq = arg.indexOf('=');
    if (eq !== -1) {
      key = arg.slice(0, eq);
      val = arg.slice(eq + 1);
    } else {
      val = argv[++i];
    }
    if (val === undefined || val === '') fail(`${key} 缺少取值`);
    switch (key) {
      case '--arch': cfg.arch = val; break;
      case '--version': cfg.version = val; break;
      case '--node-abis': cfg.nodeAbisRaw = val; break;
      case '--pty-dir': cfg.ptyDir = path.resolve(val); break;
      case '--out': cfg.outDir = path.resolve(val); break;
      default: fail(`未知选项: ${key}\n${USAGE}`);
    }
  }
}

function resolveConfig() {
  if (!ARCHES.includes(cfg.arch)) fail(`--arch 必须是 ${ARCHES.join(' 或 ')}，收到 '${cfg.arch || '(空)'}'`);

  if (!cfg.version) {
    if (process.env.COTFEA_VERSION) {
      cfg.version = process.env.COTFEA_VERSION.replace(/^v/, '');
    } else {
      const pkgJson = JSON.parse(fs.readFileSync(path.join(ROOT, 'package.json'), 'utf8'));
      if (!pkgJson.version) fail('根 package.json 无 version，请传 --version');
      cfg.version = pkgJson.version;
    }
  }
  if (!/^[0-9][A-Za-z0-9.+~-]*$/.test(cfg.version)) fail(`版本号不合法: ${cfg.version}`);

  const raw = cfg.nodeAbisRaw || '18,20,22,26';
  cfg.abis = raw.split(',').map((s) => Number(s.trim())).filter((n) => Number.isInteger(n) && n > 0);
  if (cfg.abis.length === 0 || cfg.abis.some((m) => !(m in NODE_ABI))) {
    fail(`--node-abis 只支持 ${Object.keys(NODE_ABI).join(',')}，收到 '${raw}'`);
  }

  cfg.ptyDir = cfg.ptyDir || path.join(ROOT, 'build', 'pty');
  cfg.outDir = cfg.outDir || path.join(ROOT, 'dist');
}

function prepareStage(pkg) {
  // staging 放在 packaging/<pkg>/build/，.gitignore 已忽略 packaging/**/build/。
  const stage = path.join(ROOT, 'packaging', pkg, 'build');
  fs.rmSync(stage, { recursive: true, force: true });
  fs.mkdirSync(path.join(stage, 'DEBIAN'), { recursive: true });
  return stage;
}

/** 写入 DEBIAN/control（注入 Version / Architecture）与全部 maintainer scripts。 */
function installDebianFiles(pkg, stage) {
  const srcDir = path.join(ROOT, 'packaging', pkg, 'debian');
  let control = fs.readFileSync(path.join(srcDir, 'control'), 'utf8');
  control = control
    .replace(/^Version:.*$/m, `Version: ${cfg.version}`)
    .replace(/^Architecture:.*$/m, `Architecture: ${cfg.arch}`);
  if (control.includes('@VERSION@') || control.includes('@ARCH@')) {
    fail(`${pkg}/debian/control 的占位符未被替换`);
  }
  if (/^Depends:.*nodejs/m.test(control)) {
    fail(`${pkg}/debian/control 不得 Depends: nodejs。Node 由启动服务的用户在运行时提供，不是安装依赖`);
  }
  fs.writeFileSync(path.join(stage, 'DEBIAN', 'control'), control, 'utf8');

  for (const script of ['preinst', 'postinst', 'prerm', 'postrm']) {
    const src = path.join(srcDir, script);
    mustExist(src, 'maintainer script 缺失');
    const dst = path.join(stage, 'DEBIAN', script);
    fs.copyFileSync(src, dst);
    fs.chmodSync(dst, 0o755);
  }
  // 不再携带 conffiles。配置在启动服务的用户目录里，不进 /etc。
  const conffiles = path.join(srcDir, 'conffiles');
  if (fs.existsSync(conffiles)) {
    fs.copyFileSync(conffiles, path.join(stage, 'DEBIAN', 'conffiles'));
  }
}

/** NOTICE 要求：把上游许可文本保留在每包的 /usr/share/doc 下。 */
function installDocs(pkg, stage) {
  const docDir = path.join(stage, 'usr', 'share', 'doc', `cotfea-${pkg}`);
  fs.mkdirSync(docDir, { recursive: true });
  for (const f of ['LICENSE', 'NOTICE']) {
    const src = path.join(ROOT, f);
    if (fs.existsSync(src)) fs.copyFileSync(src, path.join(docDir, f));
  }
  const licSrc = path.join(ROOT, 'LICENSE');
  const licenseText = fs.existsSync(licSrc) ? fs.readFileSync(licSrc, 'utf8') : 'MIT License\n';
  fs.writeFileSync(
    path.join(docDir, 'copyright'),
    `CotfeaOS ${pkg} package\nCopyright 2026 FooTearth and CotfeaOS contributors\n\nLicensed under the MIT License. Full text below.\n\n${licenseText}`,
    'utf8',
  );
}

function pickServerBundle() {
  for (const candidate of SERVER_BUNDLE_CANDIDATES) {
    const p = path.join(ROOT, candidate);
    if (fs.existsSync(p)) return p;
  }
  fail(`找不到 server bundle，期望其中之一: ${SERVER_BUNDLE_CANDIDATES.join(' / ')}（先跑 pnpm -r build）`);
}

/** 组装 cotfea-server 目录树。 */
function assembleServer() {
  const stage = prepareStage('server');
  installDebianFiles('server', stage);
  installDocs('server', stage);

  const helper = path.join(stage, 'usr', 'bin', 'cotfea-service');
  fs.mkdirSync(path.dirname(helper), { recursive: true });
  fs.copyFileSync(path.join(ROOT, 'packaging', 'cotfea-service.sh'), helper);
  fs.chmodSync(helper, 0o755);
  const helperLib = path.join(stage, 'usr', 'lib', 'cotfea-server', 'cotfea-service');
  fs.mkdirSync(path.dirname(helperLib), { recursive: true });
  fs.copyFileSync(path.join(ROOT, 'packaging', 'cotfea-service.sh'), helperLib);
  fs.chmodSync(helperLib, 0o755);

  const resolver = path.join(stage, 'usr', 'lib', 'cotfea-server', 'resolve-node.sh');
  fs.mkdirSync(path.dirname(resolver), { recursive: true });
  fs.copyFileSync(path.join(ROOT, 'packaging', 'resolve-node.sh'), resolver);
  fs.chmodSync(resolver, 0o644);

  const exampleDst = path.join(stage, 'usr', 'lib', 'cotfea-server', 'config.example.json');
  fs.mkdirSync(path.dirname(exampleDst), { recursive: true });
  fs.copyFileSync(path.join(ROOT, 'packaging', 'server', 'config.json'), exampleDst);
  fs.chmodSync(exampleDst, 0o644);

  const bundleDst = path.join(stage, 'usr', 'lib', 'cotfea-server', 'server.mjs');
  fs.mkdirSync(path.dirname(bundleDst), { recursive: true });
  fs.copyFileSync(pickServerBundle(), bundleDst);
  fs.chmodSync(bundleDst, 0o644);

  // 本架构的 4 个 ABI 变体（全矩阵 2 arch × 4 = 8 份由 CI 编译）。
  for (const major of cfg.abis) {
    const abi = NODE_ABI[major];
    const dirName = `${abi}-linux-${cfg.arch}`;
    const src = path.join(cfg.ptyDir, dirName, 'pty.node');
    mustExist(src, `CI 必须先在 Node ${major}(ABI ${abi}) / ${cfg.arch} 上编译 node-pty；目标机绝不现场 rebuild`);
    const dstDir = path.join(stage, 'usr', 'lib', 'cotfea-server', 'pty', dirName);
    fs.mkdirSync(dstDir, { recursive: true });
    const dst = path.join(dstDir, 'pty.node');
    fs.copyFileSync(src, dst);
    fs.chmodSync(dst, 0o644);
    log(`  汇入 PTY 变体: ${dirName}/pty.node  (Node ${major})`);
  }

  const unit = path.join(stage, 'usr', 'lib', 'systemd', 'user', 'cotfea-server.service');
  fs.mkdirSync(path.dirname(unit), { recursive: true });
  fs.copyFileSync(path.join(ROOT, 'packaging', 'server', 'systemd', 'cotfea-server.service'), unit);
  fs.chmodSync(unit, 0o644);

  // 不创建 /var/lib/cotfea，也不创建系统账号。数据和配置在启动该用户服务的
  // 那个用户的 XDG 目录里，由进程在首次启动时创建。

  return stage;
}

/** 组装 cotfea-client 目录树。 */
function assembleClient() {
  const stage = prepareStage('client');
  installDebianFiles('client', stage);
  installDocs('client', stage);

  const share = path.join(stage, 'usr', 'share', 'cotfea-client');
  const clientDist = path.join(ROOT, 'apps', 'client', 'dist');
  mustExist(clientDist, '需要 Vite 静态产物，先跑 pnpm -r build');
  fs.cpSync(clientDist, share, { recursive: true });

  // terminal 组件静态产物：若 client 构建已内联则允许缺失。
  const terminalDist = path.join(ROOT, 'apps', 'terminal', 'dist');
  if (fs.existsSync(terminalDist)) {
    fs.cpSync(terminalDist, path.join(share, 'apps', 'terminal'), { recursive: true });
    log('  汇入 apps/terminal/dist -> /usr/share/cotfea-client/apps/terminal');
  } else {
    log('  提示: apps/terminal/dist 不存在，视为 client 构建已内联组件静态资源');
  }

  const serveSrc = path.join(ROOT, 'apps', 'client', 'serve.mjs');
  mustExist(serveSrc, '自带轻静态服务应位于 apps/client/serve.mjs');
  const serveDst = path.join(stage, 'usr', 'lib', 'cotfea-client', 'serve.mjs');
  fs.mkdirSync(path.dirname(serveDst), { recursive: true });
  fs.copyFileSync(serveSrc, serveDst);
  fs.chmodSync(serveDst, 0o644);

  const clientResolver = path.join(stage, 'usr', 'lib', 'cotfea-client', 'resolve-node.sh');
  fs.copyFileSync(path.join(ROOT, 'packaging', 'resolve-node.sh'), clientResolver);
  fs.chmodSync(clientResolver, 0o644);

  const clientCli = path.join(stage, 'usr', 'lib', 'cotfea-client', 'cotfea-service');
  fs.copyFileSync(path.join(ROOT, 'packaging', 'cotfea-service.sh'), clientCli);
  fs.chmodSync(clientCli, 0o755);

  const unit = path.join(stage, 'usr', 'lib', 'systemd', 'user', 'cotfea-client.service');
  fs.mkdirSync(path.dirname(unit), { recursive: true });
  fs.copyFileSync(path.join(ROOT, 'packaging', 'client', 'systemd', 'cotfea-client.service'), unit);
  fs.chmodSync(unit, 0o644);

  return stage;
}

/** 出 1 个 .deb + 1 个 .tar.gz；文件名含版本与架构。 */
function buildArtifacts(pkg, stage) {
  const deb = path.join(cfg.outDir, `cotfea-${pkg}_${cfg.version}_${cfg.arch}.deb`);
  const tgz = path.join(cfg.outDir, `cotfea-${pkg}_${cfg.version}_${cfg.arch}.tar.gz`);
  for (const f of [deb, tgz]) fs.rmSync(f, { force: true });

  // --root-owner-group 保证包内文件属主为 root:root（而非 CI runner 用户）。
  run('dpkg-deb', ['--build', '--root-owner-group', stage, deb]);
  // tarball = 解包后的目录树（去掉仅 dpkg 需要的 DEBIAN/），便于审阅，
  // 以及在没有 dpkg 的机器上按同一棵目录安装。--owner/--group 0 让成员属主
  // 是 root，而不是 CI runner 的 uid。
  run('tar', ['-czf', tgz, '-C', stage, '--exclude=./DEBIAN', '--owner=0', '--group=0', '.']);
  return [deb, tgz];
}

/** 用 sha256sum 生成 SHA256SUMS（在 outDir 内用相对文件名，便于 sha256sum -c）。 */
function writeChecksums(files) {
  const names = files.map((f) => path.basename(f));
  const r = spawnSync('sha256sum', names, { cwd: cfg.outDir, encoding: 'utf8' });
  if (r.error || r.status !== 0) fail(`sha256sum 执行失败: ${r.error ? r.error.message : r.stderr}`);
  fs.writeFileSync(path.join(cfg.outDir, 'SHA256SUMS'), r.stdout, 'utf8');
}

function main() {
  parseArgs(process.argv.slice(2));
  resolveConfig();
  // 骨架期仓库尚未提交 pnpm-lock.yaml（本机无法启动外部进程，锁文件只能由
  // Linux / CI 真实生成，手写伪造会破坏依赖树与 integrity 校验）。pnpm 在 CI
  // 环境下默认冻结，故无锁文件时必须显式 --no-frozen-lockfile；一旦维护者
  // 把生成的锁文件提交回仓库，本分支自动回到可复现的 --frozen-lockfile。
  const hasLockfile = fs.existsSync(path.join(ROOT, 'pnpm-lock.yaml'));
  fs.mkdirSync(cfg.outDir, { recursive: true });
  log(`version=${cfg.version} arch=${cfg.arch} nodeAbis=${cfg.abis.join(',')}`);
  log(`ptyDir=${rel(cfg.ptyDir)} outDir=${rel(cfg.outDir)}`);

  if (cfg.skipInstall) log('跳过 pnpm install（--skip-install）');
  else if (hasLockfile) run('pnpm', ['install', '--frozen-lockfile']);
  else {
    log('骨架期：仓库未提交 pnpm-lock.yaml，本次以 --no-frozen-lockfile 安装并生成锁文件');
    log('请在首次 Linux / CI 构建后把生成的 pnpm-lock.yaml 提交回仓库，以恢复可复现的冻结安装');
    run('pnpm', ['install', '--no-frozen-lockfile']);
  }

  if (cfg.skipBuild) log('跳过 pnpm -r build（--skip-build）');
  else run('pnpm', ['-r', 'build']); // server / client / terminal 三工程

  const serverStage = assembleServer();
  const clientStage = assembleClient();

  const artifacts = [
    ...buildArtifacts('server', serverStage),
    ...buildArtifacts('client', clientStage),
  ];
  writeChecksums(artifacts);

  log(`完成：${artifacts.length} 个产物 + SHA256SUMS 位于 ${rel(cfg.outDir)}`);
  for (const f of artifacts) log(`  ${path.basename(f)}`);
  log(`本架构产出 1 个 server .deb（内含 ${cfg.abis.length} 个 ABI 变体）；`);
  log(`release 矩阵 amd64+arm64 共覆盖 2×${cfg.abis.length} 份 .node、4 个 .deb artifact。`);
}

main();
