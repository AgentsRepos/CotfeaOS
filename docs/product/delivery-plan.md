# CotfeaOS 项目交付方案（基线 v3.1）

> **状态**：Phase 2 合成稿，2026-11-27。由主理人基于场景侧 v3 定稿（许研）与
> 架构侧 v3 定稿（梁承宇）合成，并叠加主理人裁决 19 ~ 23。
> 本文件是**实现与验收的总纲**；需求事实源仍是 [requirements.md](requirements.md)，
> 裁决与被否决方案见 [decisions.md](decisions.md)，可判定验收见
> [acceptance.md](acceptance.md)。
> **本机无法启动外部进程**，构建 / 测试不能实跑；CI 是唯一实际验证入口。

## 1. 执行摘要

本期交付「**方案 + 可运行骨架**」：一个 monorepo 仓库 + 两个独立 `.deb` 安装包，
装完起服务后浏览器打开 `:8080`，**除首次填 server 地址外 0 条手工改配置**，
走通 首次初始化 → 登录 → 完整桌面窗口系统 → 真实 shell 终端 → 登出。

- 两个包：`cotfea-server`（Node API，仅 `/api/*`，默认 `127.0.0.1:8081`）、
  `cotfea-client`（Vue3 静态产物 + 自带轻静态服务 `:8080`）。
- 两个**本期必须落地的实现项**：完整桌面窗口系统 WindowManager（多开 / 拖拽移动 /
  层级 / 焦点 / 三按钮 / 任务栏恢复）、真实 shell 终端组件 `apps/terminal`
  （client 窗口 + server PTY/WS 双侧参考实现）。占位仅限后续四组件图标。
- 基线 v3.1 已定稿（变更 9），并由**变更 12** 纠正窗口系统范围：Node 作外部环境、
  deb 不 vendor Node、不锁 22、账号库为纯 JS 原子 JSON；开箱即用机制交架构侧实现期选型。

## 2. 交付物清单

| 类别 | 内容 |
|---|---|
| 根仓编排 | `package.json`、`pnpm-workspace.yaml`、`Taskfile.yml`、`LICENSE`、`NOTICE`、`install.sh`、`README.md` + `README.zh-CN.md`、`.gitignore` |
| 三个独立工程 | `apps/server/`、`apps/client/`、`apps/terminal/`（各自独立 `package.json` + 双语 README + 源码，可单独构建） |
| 打包 | `packaging/{server,client}/debian/{control,postinst,prerm,postrm}` + systemd unit、`scripts/build.mjs` |
| CI / release | `.github/workflows/{ci.yml,release.yml}` |
| 产品文档 | `docs/product/`（本目录，统一中文） |
| release 产物 | amd64 / arm64 各 `cotfea-server.deb` + `cotfea-client.deb`（4 个 artifact）、各自 `tar.gz`、`SHA256SUMS`、release notes |

## 3. 架构总览

### 3.1 两包边界与数据流

| 包 | 监听 | 落地目录 | unit |
|---|---|---|---|
| `cotfea-server` | `127.0.0.1:8081`（仅回环，对外由使用者自行反代） | `/usr/bin/cotfea-service`、`/usr/lib/cotfea-server/{server.mjs, resolve-node.sh, pty/<abi>-linux-<arch>/pty.node}`。配置与数据在启动用户的 XDG 目录（默认 `~/.config/cotfea`、`~/.local/state/cotfea`） | `/usr/lib/systemd/user/cotfea-server.service` |
| `cotfea-client` | `:8080` | `/usr/share/cotfea-client`（SPA + 组件静态）、`/usr/lib/cotfea-client/serve.mjs`、`/usr/lib/cotfea-client/cotfea-service` | `/usr/lib/systemd/user/cotfea-client.service` |

浏览器取 client 静态（含 CSP）→ 首次填 server 地址 → 跨域 `Authorization: Bearer <token>`
→ server 统一鉴权 → 纯 JSON 账号库；终端 WS → `node-pty` → bash（身份 = 执行 `systemctl --user` 的用户，且不是 root）。
两包互不 `Depends`、可独立安装，也不 `Depends: nodejs`。两 unit 都是用户服务，没有 `User=`。

### 3.2 开箱即用来源校验（裁决 21，采纳架构侧选型 (c)）

首次 `POST /setup/admin` 成功时，把**该请求的 Origin** 写入
该用户状态目录的 `origins.json`（默认 `~/.local/state/cotfea/origins.json`）并锁定为唯一白名单项（仅登记一次、不自动追加），
此后所有 `/api/*` 与 WS Upgrade 仅放行该 Origin，其余 403。白名单随账号库持久化、
重启保持。未初始化窗口期 `OPTIONS` 与 `/setup/*`、`/meta` 放行任意 Origin。

- 否决 (a) 静态默认放行：反代后 Origin 不可预知，要么强迫手工编辑白名单、要么退化为放行任意 Origin。
- 否决 (b) client 同源反代 `/api/*`：与「跨域直连 + `serverId` 键控多 server 预留」冲突，且令轻静态服务变重。
- **抢跑风险用既有约束收敛**：server 默认仅回环 ⇒ 使用者应**先在本机完成首次 setup，
  再配置反代对外**；README / `install.sh` 显式写出该顺序。管理员二次确认列后续增强，本期不做。
- **Bearer token 是真正鉴权边界**，CORS 仅浏览器侧护栏。

### 3.3 认证与账号库

- **长期 token**：`randomBytes(32)`，无过期 / 无刷新，仅登出或删账号失效；server 侧存
  **SHA-256 指纹**（非明文）到该用户的状态目录，校验比对指纹，重启保持。
- **scrypt**：随机 16B salt、N=16384/r=8/p=1，格式 `scrypt$salt$hash`，`timingSafeEqual`。
- **纯 JS 原子 JSON**：写 `*.tmp.<pid>` → `fsync` → `renameSync` 原子替换；单文件一次替换即「事务」。
- **setup 并发防护**：`init.lock` 以 `O_EXCL` 独占创建 → 写前二次校验 `initialized`
  → 原子替换 → 释放；并发第二请求 `409 ALREADY_INITIALIZED`。
- 错误密码与账号不存在统一 `401 BAD_CREDENTIALS` 同文案，对不存在账号也执行一次 scrypt 抹平时序。
- 每 server 独立账号库 / 初始化 / 会话，无 SSO；多 server 仅 `serverId` 键控架构预留。

### 3.4 API 契约（base `/api/_core/v1`）

统一响应 `{ok:true,data}` / `{ok:false,error:{code,message}}`。

| API | 方法 | 说明 | 错误码 |
|---|---|---|---|
| `/setup/status` | GET | `{initialized,serverVersion,apiVersion,minClientVersion}`（公开） | 500 |
| `/setup/admin` | POST | `{username,password}` → `{user,token}`＋登记 Origin | 400 / 409 ALREADY_INITIALIZED / 422 WEAK_PASSWORD |
| `/auth/login` | POST | `{username,password}` → `{user,token}` | 401 BAD_CREDENTIALS / 409 NOT_INITIALIZED |
| `/auth/logout` | POST | 删 token | 401 |
| `/auth/me` | GET | `{user}` | 401 |
| `/apps` | GET | terminal active + 4 占位 | 401 |
| `/meta` | GET | 版本与终端能力（公开） | — |
| `/api/terminal/v1/ws` | GET(Upgrade) | 终端 WS，**无 query 凭据**（裁决 20） | 401 / 403 |

`401` 无 / 失效 token；`403` Origin 不在白名单或越权；`409` 状态冲突。
`OPTIONS` 放行 `GET,POST,OPTIONS` 与头 `Authorization,Content-Type`，`Vary: Origin`。
**一次性 ticket 与 `/api/terminal/v1/session` 端点已由裁决 20 删除**。

### 3.5 窗口系统（本期实现项，变更 12 后为完整桌面窗口系统）

框架层自研 **WindowManager** + Pinia 独占实例注册表；组件只读 `ctx.window`，
不得自管层级 / 焦点。四态 `normal ↔ maximized`、
`normal|maximized → minimized(→prevState / prevRect)`、`any → closed`
（注销实例并 `unmount()`）；注册表仅内存、不落盘。

**本期必须实现的能力**（变更 12）：

| 能力 | 实现口径 |
|---|---|
| 多开 | 实例注册表按 `windowId` 持有，重复点终端图标新建实例 |
| **拖拽移动** | 标题栏 `pointerdown` 起拖；拖拽期只改 DOM `transform: translate3d(x,y,0)` 并用 `requestAnimationFrame` 节流，**不逐帧写 Pinia**；`pointerup` 一次性把 `x/y` 提交到注册表 |
| **层级 / 焦点** | WindowManager 维护 `activeId` 与单调递增 `nextZ`；点击任一窗口（含从任务栏恢复）即置顶、设为活动窗口，焦点态（标题栏 / 边框 / 阴影）视觉可见 |
| **三按钮** | 最大化填满可用桌面区并快照 `prevRect` 供还原；最小化用 `v-show` 隐藏但**保留组件实例**（xterm.js 与 WS 不断开），快照 `prevState`；关闭才从注册表移除并 `unmount()` |
| **任务栏 / Dock 恢复** | 顶栏或底栏列出所有非 `closed` 窗口；点击最小化项恢复到 `prevState` / `prevRect` 并置顶，**不新建实例**；点击已聚焦窗口可再次最小化 |

组件入口 `mount(el, ctx)` / `unmount()`；`ctx.fetchApi()` 按 `serverId` 键控并自动附 Bearer、
`ctx.serverId`。`manifest.json` 字段：`id / name{en,zh-CN} / version / icon / entry /
route / apiNamespace / backend / permissions / status / kind /
window{defaultWidth,defaultHeight,defaultX,defaultY,maximizable,minimizable,singleton}`。

> **Vue3 适配结论**：Vue 适合大画幅可拖拽窗口，风险在拖拽期状态与渲染策略而非框架
> 本身；按上表 `transform` + `rAF` + `mouseup` 提交 + `v-show` 保实例即可避免逐帧
> 响应式写入导致的重渲染抖动。第三方库最多借手势层，不接管窗口状态主权。

### 3.6 终端组件（本期实现项，双侧契约参考实现）

- **client**：`apps/terminal` 的 xterm.js 窗口，`backend` 指向 `/api/terminal/v1`；
  输入 / 输出 / resize 经 WS 帧。
- **server**：`node-pty` + Hono Node WebSocket（`@hono/node-ws` / `ws`；上一选型为 Fastify WebSocket）；固定 `bash`（`config.json: terminal.shell` 可改）；
  shell 身份 = 执行 `systemctl --user` 的非 root 用户，无账号映射 / sudo / 沙箱。
- **鉴权（裁决 20）**：WS 建连后**首帧认证消息**携带 token → 校验通过才 `spawn`；
  失败即关闭 WS、**不创建 PTY、无 shell 输出**。token 不进 URL / query / 日志。
  不用一次性 ticket。
- **关窗即杀（裁决 22）**：WS `close` / `error` 立即 `pty.kill()` +
  `process.kill(-pid,'SIGKILL')` 杀整个进程组；**网络中断靠 WS ping/pong 探活**
  判定断连后同样立即杀（ping/pong 是连接存活检测，不是空闲超时 / 兜底回收线程）。
  无孤儿进程，不设空闲超时 / 宽限 / 兜底线程。
- 终端连当前选中 server 的 shell，切 server 关闭旧 WS 并杀旧 PTY、不复用会话。
- **本期不做**：命令白 / 黑名单、命令审计日志、空闲超时、并发 PTY 上限。

### 3.7 Node 外部环境方案 A（裁决 23）

- 两包**不** `Depends: nodejs`，**不 vendor Node、不锁 22**；安装不需要 Node。启动脚本在该用户环境里解析 Node >= 18（含 nvm、fnm、mise 等），不硬编码 Node 路径，也不用 root 的 PATH。mise 用数据目录里的真实二进制（默认 `~/.local/share/mise/installs/node`），不用 shim。
- **node-pty 不基于 N-API**（架构侧核实：仍用 NAN、官方要求本地编译、社区以
  `node-gyp rebuild` 解决二进制不兼容）⇒ 不可假定跨 Node 大版本 ABI 稳定。
- **编译矩阵**：`Node 18/20/22/26 × amd64/arm64` = 8 份 `.node`，按 `node-gyp-build` 约定
  置 `/usr/lib/cotfea-server/pty/<node_abi>-linux-<arch>/pty.node`，运行时按
  `process.versions.modules` 选目录加载 → **每 arch 仍只需 1 个 `.deb`**（内含 4 个 ABI
  变体），release 保持「两包 × 两架构」4 个 artifact。覆盖外 Node 版本终端明确报错、
  **不在目标机编译**。Node 26 / ABI 147 在裁决 23 的矩阵上扩展，amd64 / arm64 各加一份，合计 8 份；历史裁决记录保持原样。
- **已知限制（如实标注）**：Debian 12 官方源 Node 18.19.0 满足；Ubuntu 22.04 官方源
  仅 12.22.9 不满足 → 需 NodeSource 或改用 Ubuntu 24.04。属运行时前提依赖，
  不计入「0 改配置」，README / `install.sh` 显式列出。

### 3.8 打包与 release

- `scripts/build.mjs --arch <amd64|arm64>`：`pnpm install`（有 `pnpm-lock.yaml`
  则 `--frozen-lockfile`；骨架期无锁文件则 `--no-frozen-lockfile` 生成，见裁决 28）
  → `pnpm -r build`（三工程）→ 汇入对应 ABI 的 `.node` → 组装 `packaging/{server,client}`
  - **构建脚本白名单（裁决 29）**：根 `package.json` 声明 `pnpm.onlyBuiltDependencies:
    ["esbuild"]`。pnpm 10 默认拦截依赖 `postinstall`（警告级），只放行 Vite /
    server 打包所需的 esbuild；**不放行 node-pty** —— 其 `.node` 由 CI 独立预编译
    8 份、经 `apps/server/build.mjs` 的 ABI 惰性加载 shim 使用，workspace 安装期
    无需编译，误放行反而会在缺编译工具链的 job 触发 node-gyp 失败。
  目录树 → `dpkg-deb --build` 出 2 个 `.deb` → 各出 `tar.gz` → `sha256sum` 生成 `SHA256SUMS`。
- **`cotfea-service` 一个命令管两个服务**：`start|stop|restart|status|enable|disable|run|env|update` 必须带且只带 `server` 或 `client`；`enable`/`disable` 可加 `--now`，仍只动那一个；`daemon-reload` 不带服务名。除 `update` 外全部走 `systemctl --user`，拒绝 root，不 enable-linger。`update` 只更新被点名的那一个包，成功后只重载并 restart 那一个服务，不 enable。`run` 由 `ExecStart` 前台调用。
- **unit 要点**：用户服务，`Type=simple`、无 `User=`、`Restart=on-failure`、
  `RestartPreventExitStatus=78`、`NoNewPrivileges=true`、`ProtectSystem=strict`、`PrivateTmp=true`、
  `WantedBy=default.target`；server 加 `StateDirectory=cotfea`、`ConfigurationDirectory=cotfea`、
  `ReadWritePaths=%h`；server `ExecStart=/usr/bin/cotfea-service run server`；client `ExecStart=/usr/lib/cotfea-client/cotfea-service run client`。
  `postinst` 两包**只对已运行的用户 manager 做 `systemctl --user daemon-reload`，不 enable / start，不 enable-linger**。
- **workflow**：`ci.yml`（lint / typecheck / build + 原生模块编译冒烟 + deb 构建与
  `dpkg-deb -c` 校验）为实际验证入口；`release.yml`：`on push tags v*` +
  `workflow_dispatch` → matrix `[amd64,arm64]` → `build.mjs --arch` → upload-artifact
  → publish job 汇总 `SHA256SUMS` + notes → `gh release create`。
- **`install.sh`**：在线路径读取 `AgentsRepos/CotfeaOS` 最新稳定 GitHub Release，
  只走 HTTPS，对照该 Release 的 `SHA256SUMS` 校验后安装本架构的包。不带选择器时
  安装 `cotfea-server` 与 `cotfea-client`；参数 `server` / `client`（或
  `--server` / `--client`）只装其中一个，两个都写与不写相同。只校验、只下载被选中的
  包，未选中的包不必存在。两包版本必须一致的检查只在同时安装时生效。
  `server` / `client` 不是目录名；目录真的叫这个名字时用 `--local server`。
  有 `dpkg` 时装 `.deb`；没有 `dpkg` 时才把对应 tar.gz 解到系统根（它们是包目录树，
  不是可搬迁前缀，因此没有 `~/.local` 安装；Node 仍是外部环境，不在包内）。
  `./install.sh --local ./dist`（无参数且 `./dist` 目录存在时同样）只装本地目录，
  不访问 GitHub，且目录内必须有 `SHA256SUMS`。`--download`、`--online`、`--arch`
  都能带这个选择器。各路径都要求本机已有 Node.js >= 18，并且**不 enable / start**。
  server 仍只听 `127.0.0.1:8081`，client 默认仍听 `0.0.0.0:8080`。尚无 Release
  时在线路径明确失败并提示本地构建；脚本不创建 tag / Release。tarball 成员属主
  由 `build.mjs` 写成 root（`--owner=0 --group=0`），避免记下 CI runner 的 uid。

### 3.9 目录树（Phase 3 落盘依据）

```
CotfeaOS/
├── package.json · pnpm-workspace.yaml · Taskfile.yml
├── README.md · README.zh-CN.md · LICENSE · NOTICE · install.sh · .gitignore
├── apps/
│   ├── server/    package.json·双README·src/{index,app,routes/,plugins/{auth,cors,ws},db/,terminal/,schemas/}·build.mjs·test/
│   ├── client/    package.json·双README·index.html·vite.config.ts
│   │              src/{window-manager/{registry,state-machine,WindowHost},stores/window,views/{Setup,Login,Desktop},connection/,apps-registry.ts}·serve.mjs
│   └── terminal/  package.json·双README·manifest.json·src/{index.ts(mount/unmount),Terminal.vue,xterm/}·dist/
├── packaging/{server,client}/debian/{control,postinst,prerm,postrm} + systemd/
├── scripts/build.mjs · .github/workflows/{ci.yml,release.yml}
└── docs/product/（本目录，统一中文）
```
三工程各独立 `package.json`、双语 README、独立源码，可单独 `pnpm install && pnpm build`；
根 workspace 仅编排。

## 4. 主理人裁决（与成员定稿的差异）

| 裁决 | 结论 | 原因 |
|---|---|---|
| 19 | **AC 编号不重编**（沿用 AC-1~21，AC-14/21 作废），场景侧 v3 实质判定内容映射并入 | 6 处以上文档引用现有编号，重编会引用断裂、返工 |
| 20 | **否决架构侧一次性 ticket 方案**，坚持首帧认证；删除 `?ticket=` 与 `/session` 端点；**修正 AC-19** 为「首帧认证失败即关闭、不创建 PTY」 | ticket 已在基线否决（增加服务端状态 / TTL / 吊销复杂度，违背「不增加复杂度」）；ticket 进 query 仍会被日志记录；安全实质由首帧认证满足 |
| 21 | 采纳开箱即用 **(c)** 首次 setup 登记 Origin；抢跑风险用「先本机 setup 再反代」既有约束收敛 | 不新增二次确认机制，符合最简原则 |
| 22 | 采用 **WS ping/pong 探活**实现「断网也杀 PTY」 | 明确属连接存活检测，不属于变更 8 排除的空闲超时 / 兜底回收线程 |
| 23 | 采信 **node-pty 非 N-API**、6 份 `.node` 矩阵、每 arch 1 个 deb；采纳 **token 存 SHA-256 指纹**；明确未初始化期公开端点白名单 | 架构侧核实有据；细化不增加复杂度 |
| 24 | **窗口系统范围纠正**：旧「基础多窗口不做拖拽 / 层级 / 焦点 / 任务栏恢复」作废，升级为完整桌面窗口系统；按裁决 19 不重编 AC 编号，新能力并入 AC-12 / AC-13；仅保留「窗口布局持久化」为后续 | 有最小化 + 层级却无恢复入口 ⇒ 窗口永久丢失，逻辑不自洽；用户明确多窗口本就含拖拽 / 层级 / 焦点。状态主权仍归框架层 WindowManager（§3.5） |
| 25 | **本期不做版本门禁**：`/meta` / `/setup/status` 仍返回版本字段作架构预留，但 client 不加请求头 / 前端提示、server 不加拒绝分支、CI 不加冒烟断言 | AC-1~21 未覆盖、变更 8-2「不增加复杂度」、§6 把兼容跨度列为【待确认】后续项；§7「门禁」只是风险应对方向 |
| 26 | **软件版本统一 `0.1.0`**：`3.1` 是需求基线文档号，不是软件版本；`API_VERSION='v1'` 保持不变 | `MIN_CLIENT_VERSION='3.1.0'` 会在未来启用门禁时把 `0.1.0` client 全部误拒，属埋雷 |
| 27 | **client unit `ExecStart=/usr/bin/env node ...`** | systemd 要求首个 token 绝对路径（`ExecStart=node` 不可行），但 §3.7 禁止硬编码 Node 路径；`/usr/bin/env` 同时满足两条 |
| 28 | **骨架期条件式安装**：`ci.yml` / `build.mjs` / `Taskfile.yml` 三处安装入口改为「有 `pnpm-lock.yaml` → `--frozen-lockfile`；无 → `--no-frozen-lockfile` 生成并提示提交」 | 全仓无锁文件，而 pnpm 在 CI 下默认冻结 ⇒ 原 `ci.yml` 第一步与 `release.yml`→`build.mjs` 必然 `ERR_PNPM_NO_LOCKFILE` 中断，根本到不了冒烟。本机无法启动外部进程、pnpm 未安装，锁文件只能由 Linux / CI 真实生成；手写伪造会破坏依赖树与 integrity 校验。**不伪造锁文件、不放弃冻结语义**：维护者提交锁文件后自动恢复可复现安装 |
| 29 | **pnpm 10 构建脚本白名单**：根 `package.json` 加 `pnpm.onlyBuiltDependencies: ["esbuild"]`，只放行 esbuild、绝不放行 node-pty | 防御性固化，**非 CI 首步阻断**（pnpm 10 拦截是警告级，硬错误属 pnpm 11 `strictDepBuilds`）。放行 esbuild 保证 Vite / server 打包拿到原生二进制；不放行 node-pty 是裁决 23 的直接推论 —— `.node` 由 CI 独立预编译、运行时 ABI 惰性加载，workspace 安装期无需编译，误放行会在缺 `build-essential` / `python3` 的 job 触发 node-gyp 失败 |

## 5. 验收映射

- 可判定验收见 [acceptance.md](acceptance.md)：AC-1 ~ AC-13、AC-15 ~ AC-20 为本期门槛，
  AC-14 / AC-21 不适用；安全类任一失败即阻断发布。
- 窗口（AC-12 / 13，变更 12 后含拖拽移动 / 层级 / 焦点 / 三按钮 / 任务栏恢复）
  与终端（AC-17 ~ 20）必须以**可运行实现**通过，不得占位替代。
- 架构侧的 11 步 Linux 验证与 CI 冒烟设计见 §6。

## 6. 验证与 CI

**Linux / CI 验证步骤**：① `corepack enable && pnpm -v` → `pnpm install --frozen-lockfile`
（`pnpm-lock.yaml` 已在仓库中；裁决 28 的无锁文件分支仍留在脚本里，只在锁文件缺失时
才会走到）→ `pnpm -r build`，单跑 `pnpm --filter @cotfea/terminal build`
验独立工程；
② `node scripts/build.mjs --arch amd64`（另 arm64）→ 2 deb + tar.gz + SHA256SUMS，
`sha256sum -c`；③ 干净 Debian 12 `dpkg -i` 两包，`dpkg-deb -c` 核对布局、
`dpkg -s` 核对**没有** `Depends: nodejs`，确认两用户 unit 未 enable；④ **仅在页面填 server 地址**，
确认无需编辑任何 CORS 文件即能 setup；⑤ 普通用户分别执行 `cotfea-service enable --now server` 与 `cotfea-service enable --now client`
（不要 sudo；需要常驻时另行 `loginctl enable-linger`），
`journalctl --user -u ... -f` 无错，`ss -ltnp` 确认 8081 仅 `127.0.0.1`；
⑥ 首访 `/setup` 建管理员 → 登录 → 桌面，开 ≥2 窗并逐项测拖拽移动、点击置顶 /
焦点态、三按钮、最小化后从任务栏恢复（不新建实例、实例数不变），xterm 执行
`whoami`（应等于启动服务的用户，且不是 root）、`bash --version`；⑦ 关窗 / 断连 / 刷新后 `ps -ef`
确认无孤儿 bash / PTY 进程组；⑧ `systemctl --user restart cotfea-server` 后刷新仍登录，
登出后 `curl :8081/api/_core/v1/auth/me` → 401；⑨ `curl -X OPTIONS -H 'Origin: http://evil'`
→ 403，新机 `/setup/status` → false 且其余 API → 409；⑩ 无 token 的 WS 首帧认证
→ 关闭且不创建 PTY；`node -p process.versions.modules` 落在已编译 ABI 集合；
⑪ 升级 deb 后该用户的账号库 / 登录态保留，purge 不删除 `~/.config/cotfea` 与 `~/.local/state/cotfea`。

**CI 验证入口**：`ci.yml` 在 amd64 / arm64 runner 装 `build-essential python3`，
按 Node 18/20/22/26 各编译 `.node` 并做加载冒烟，校验产物路径与
`process.versions.modules` 一致；容器内 `dpkg -i` + 启动 + `curl` / WS 冒烟，
失败即阻断 release。同一 workflow 的 `static-and-build` 还会跑 `scripts/test-install.sh`
（不安装、不发布）。
**GitHub Release 仍要等推送 `v*` tag 或手动运行 release workflow 之后才存在**；
在线安装脚本在那之前会明确失败，并且不会自己打 tag 或发布。

## 7. 风险与已知限制

| 风险 / 限制 | 说明 | 处置 |
|---|---|---|
| **登录即宿主机命令执行**（最高危） | 真实 shell 无沙箱 / 审计 / 并发上限 | 用户服务且拒绝 root、回环 + 自行反代、Bearer + 首帧 WS 鉴权 + Origin 校验、README 显著警示 |
| 长期 token 无过期 | 泄露即长期有效直至登出 / 删账号 | 存指纹、反代启用 TLS（建议）、README 按长期凭据警示 |
| setup 期 Origin 抢跑登记 | 恶意 Origin 抢先建管理员 | 先本机 setup 再对外反代（裁决 21）；二次确认列后续增强 |
| 断网无 TCP FIN 时 PTY 残留 | WS close 不触发 | WS ping/pong 探活（裁决 22） |
| `node-pty` 非 N-API | ABI 随 Node 大版本碎裂 | 8 份 `.node` 编译矩阵（裁决 23） |
| Ubuntu 22.04 官方源 Node 12 | 不满足 `>= 18` | NodeSource 或 Ubuntu 24.04，属运行时前提依赖、如实标注 |
| 双包版本错配 | client vX 连 server vY | **裁决 25**：本期只在 `/meta` / `/setup/status` 返回 `apiVersion` + `minClientVersion` 作架构预留，不做门禁判定；版本门禁与兼容跨度列后续迭代 |
| 本机无法实跑 | `0xC0000005` / `AccessViolationException` | 只落盘；Linux 步骤写全，CI 为实际验证入口 |
| 纯 JSON 断电一致性 | `fsync` 顺序 | 临时文件 → `fsync` → `renameSync` 原子替换 |

## 8. 实施计划（Phase 3 / 4）

- **Phase 3**：3 个并行 worker 按本方案落盘，文件区域互不重叠 ——
  ① `apps/server/`（Node API + 认证 + 原子 JSON + PTY/WS）；
  ② `apps/client/` + `apps/terminal/`（WindowManager + 视图 + xterm.js 窗口 + manifest）；
  ③ `packaging/` + `scripts/` + `.github/workflows/` + `install.sh` + `Taskfile.yml`。
  每个 worker 只写文件、**不实跑构建**（本机限制），完成后报告文件清单与静态自检。
  > **变更 12 后 ② 的 worker prompt 必须包含**：标题栏拖拽（`transform` + `rAF` +
  > `mouseup` 提交 `x/y`）、`activeId` + 递增 z-index 的层级 / 焦点、任务栏 / Dock
  > 与最小化恢复（`v-show` 保实例、`prevState` / `prevRect`）、三按钮与四态状态机；
  > 组件仍只读 `ctx.window`，不得自管层级 / 焦点。详见 §3.5。
  > **当前状态：用户「稍微停一下」后 Phase 3 暂停**，3 个 worker 已取消、
  > 零实现文件落盘；恢复前需按上述口径重写 ② 的 prompt 再重新 spawn。
- **Phase 4**：主理人静态一致性审查（API 契约、manifest 字段、AC 覆盖、
  跨文件引用、无 ticket 遗留），补根仓 README 验证步骤；实跑验证交由 CI。

> 用户未另行下令前，本方案与骨架为当前交付终点；后续四组件、多 server UI、
> 终端安全增强按 [roadmap.md](roadmap.md) 分阶段推进。
