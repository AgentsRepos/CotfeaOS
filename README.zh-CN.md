# CotfeaOS

[English](README.md) · 简体中文

CotfeaOS 是面向 Linux 的开源 Web 桌面 / NAS 管理框架，形态参照飞牛 fnOS，
定位为装在自建家庭服务器上、通过浏览器完成全部管理。

> **状态：基线 v3.1 — 已定稿（2026-11-27），并含变更 12 窗口范围纠正。** 需求基线
> 已冻结；**Phase 3 实现已落盘完成**（三个独立工程 `apps/{server,client,terminal}`、
> packaging / scripts / CI / `install.sh` / `Taskfile.yml` 均已写入），**Phase 4
> 静态一致性审查通过**（裁决 25~27 修正全部核验、跨文件契约闭合；复审另发现并
> 修复 1 处 CI 首步阻断 —— 缺 `pnpm-lock.yaml`，裁决 28）。尚未发布
> 可运行构建：本机无法启动外部进程，CI 为唯一实际验证入口。
>
> **变更 8/9**：动手前 7 条决策已定稿，遗留 2 项按推荐关闭 —— Node 作外部环境
> （`Depends: nodejs (>= 18)`、不打包进 deb、不锁 22）+ 纯 JS 原子 JSON 账号库；
> 开箱即用的具体来源校验机制交架构侧实现期定。详见 `docs/product/`。
>
> **变更 12**：「基础多窗口」升级为**完整桌面窗口系统** —— 拖拽移动、层级 / 焦点、
> 三按钮与任务栏 / 最小化恢复均纳入本期。详见 `docs/product/`。

## 本期交付内容

- **两个独立 `.deb` 包**，server / client 分离：
  - `cotfea-server` —— Node API，默认仅监听 `127.0.0.1:8081`，不托管前端
  - `cotfea-client` —— Vue3 Web 桌面，监听 `:8080`，自带轻量静态服务与 unit
- **首次初始化**：server 无用户时强制进入 `/setup` 创建管理员（用户名 + 密码哈希），
  初始化完成前其余 `/api/*` 全部拒绝。
- **登录**：用户名 + 密码，**长期有效**的 Bearer token（无过期、无刷新，登出失效），
  会话跨服务重启保持、登出与未登录拦截。
- **完整桌面窗口系统**：可同时打开多个窗口，支持标题栏拖拽移动、点击置顶与
  焦点切换（层级 / z-index 可见）；最大化 / 最小化 / 关闭均为真实状态变更，
  最小化后可从任务栏恢复。窗口位置、层级、焦点等状态由框架层 WindowManager
  统一持有，组件不自管。
- **终端组件**（`apps/terminal`）：**真实 shell** —— client 侧 xterm.js 窗口 +
  server 侧 PTY / WebSocket 端点，默认 bash、可配置；**关窗即杀 PTY 进程组**。
  它是首个真实组件，也是组件接入契约的参考实现。
- **每 server 独立**：每台 server 独立账号库、会话与初始化。多 server 连接按
  `serverId` 键控做架构预留；本期只连 1 台，无服务器列表 UI、无 SSO。
- **默认仅回环监听**：server 只绑 `127.0.0.1`，对外暴露由使用者**自行配置反向代理**。
- **开箱即用**：装完两包、起服务后，唯一手工步骤是在页面填写 server 地址，
  **0 条手工改配置**，无需手工维护 CORS 白名单文件。
- **release**：amd64 / arm64 `.deb` + tarball + `SHA256SUMS`，参照
  [`AgentsRepos/mingle-cli`](https://github.com/AgentsRepos/mingle-cli)。

## 技术栈

| 层 | 选择 |
|---|---|
| 服务端 | Node.js（**外部环境依赖**，`>= 18`）+ Hono on Node（TypeScript）。上一选型：Fastify 4 |
| 客户端 | Vue3 + TypeScript + Vite 8（Rolldown + Oxc）+ Pinia。上一选型：Vite 6 |
| 存储 | 纯 JSON 账号库（原子 `writeFile` + `rename` + `init.lock`），不用 SQLite |
| 终端 | `node-pty` + WebSocket |
| 工具链 | pnpm 10 + corepack、esbuild、`dpkg-deb` |
| 服务 | 两个 systemd unit，server 侧带 `cotfea-service` helper |
| 许可 | MIT |

> **Node.js 是外部环境依赖（变更 9 / 方案 A）**：通过 `Depends: nodejs (>= 18)`
> 声明，**不打包进 `.deb`**，也不锁 22。Debian 12 官方源 Node 18.19.0 满足；
> Ubuntu 22.04 官方源仅 12.22.9，需先启用 NodeSource（或改用 Ubuntu 24.04）——
> 这是运行时前提依赖，不是配置步骤。`node-pty` 的 `.node` 由 CI 按目标
> Node 大版本 × 架构编译。原先「Node 22 + 内置 `node:sqlite`」已弃用：
> 账号库改为原子写的纯 JSON 文件。完整分析见 `docs/product/decisions.md` §2.1。

## 仓库结构

```
README.md · README.zh-CN.md      # 项目文档（英文默认 + 中文）
docs/product/                     # 产品文档 —— 统一中文
apps/
  server/                         # Node API，独立工程
  client/                         # Web 桌面 SPA，独立工程
  terminal/                       # 终端组件，独立工程
packaging/{server,client}/        # deb control、维护脚本、systemd unit
scripts/ · .github/workflows/     # 构建与发布
```

这是 monorepo，`apps/` 下各组件为独立工程：各自带独立 `package.json`、
双语 README 与源码，可单独构建；根 workspace 只做编排。

## 文档

- [产品文档](docs/product/README.md) —— 需求基线、用户故事、验收标准、
  路线图、决策与变更记录。
- **语言约定**：产品文档统一中文；本根 README 英文默认并配中文；组件工程
  README 为双语。

## 安全须知

打开终端即获得该 server 所在主机的命令执行能力。shell 以运行 `cotfea-server`
服务的同一个 Linux 用户身份执行，不做账号映射、切换、sudo 包装或沙箱隔离。
**两个服务均以非 root 专用账号 `cotfea` 运行（已定稿）**。server 默认仅监听
`127.0.0.1`，反代层是网络边界，Bearer token 是真正的鉴权边界；token
**长期有效、无过期**，请按长期凭据对待。完整权衡见 `docs/product/decisions.md`。

## Linux 验证步骤（计划中，尚不可运行）

当前工作站无法启动外部进程，因此本机未执行任何构建或测试。在目标
Debian 12 / Ubuntu 22.04 主机上的计划步骤：

```sh
corepack enable && pnpm -v
# 骨架期：仓库尚未提交 pnpm-lock.yaml（本机无法运行 pnpm，锁文件只能由 Linux / CI
# 真实生成）。首次安装会生成它；生成后提交回仓库，CI / build.mjs / Taskfile
# 会自动切回可复现的 --frozen-lockfile 安装。
if [ -f pnpm-lock.yaml ]; then pnpm install --frozen-lockfile; else pnpm install --no-frozen-lockfile; fi
pnpm -r build
node scripts/build.mjs --arch amd64      # 以及 arm64
sha256sum -c SHA256SUMS
dpkg -i cotfea-server.deb cotfea-client.deb
# 首次使用：在页面填写 server 地址，无需手工改配置文件
systemctl enable --now cotfea-server cotfea-client
```

随后打开 `http://<host>:8080`，走通 初始化 → 登录 → 桌面 → 终端。
验证步骤将在交付方案定稿时补全。

## 许可

MIT。LICENSE 与 NOTICE 将随实现骨架一并加入。
