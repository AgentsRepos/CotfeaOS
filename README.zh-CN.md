# CotfeaOS

[English](README.md) · 简体中文

CotfeaOS 是面向 Linux 的开源 Web 桌面 / NAS 管理框架，形态参照飞牛 fnOS，
定位为装在自建家庭服务器上、通过浏览器完成全部管理。

> **状态：基线 v3.1 — 已定稿（2026-11-27），并含变更 12 窗口范围纠正。** 需求基线
> 已冻结；**Phase 3 实现已落盘完成**（三个独立工程 `apps/{server,client,terminal}`、
> packaging / scripts / CI / `install.sh` / `Taskfile.yml` 均已写入），**Phase 4
> 静态一致性审查通过**（裁决 25~27 修正全部核验、跨文件契约闭合；复审另发现并
> 修复 1 处 CI 首步阻断 —— 当时缺 `pnpm-lock.yaml`，裁决 28）。`pnpm-lock.yaml`、
> `LICENSE`、`NOTICE` 现已在仓库中。软件版本是 0.2.4。
>
> `.github/workflows/release.yml` 会在推送 `v*` tag 或手动运行时构建 4 个
> `.deb`、4 个 tarball 和 `SHA256SUMS`，再执行 `gh release create`。安装脚本读取
> 最新的稳定 Release，自己不会创建 tag，也不会发布 Release。如果还没有稳定
> Release，在线安装会明确失败并提示本地构建。CI（`.github/workflows/ci.yml`）
> 负责构建安装包并检查安装脚本。
>
> **变更 8/9**：动手前 7 条决策已定稿，遗留 2 项按推荐关闭 —— Node 作外部环境
> （不打包进 deb、不锁 22）+ 纯 JS 原子 JSON 账号库；开箱即用的具体来源校验机制
> 交架构侧实现期定。详见 `docs/product/`。
>
> **变更 18 / 19**：服务改为 systemd 用户服务。谁执行 `systemctl --user`，进程和
> 终端 shell 就是谁，而且不是 root。安装不再依赖 Node.js，deb 不再 `Depends: nodejs`。
>
> **变更 12**：「基础多窗口」升级为**完整桌面窗口系统** —— 拖拽移动、层级 / 焦点、
> 三按钮与任务栏 / 最小化恢复均纳入本期。详见 `docs/product/`。

## 安装

仅 Linux amd64 / arm64。**安装不需要 Node.js。** 两个包不 `Depends: nodejs`，
不把 Node 打进包，也不锁 22。Node.js 18 或更新版本要由之后执行
`systemctl --user` 的那个用户自己提供（PATH、nvm、fnm、volta、asdf、nodenv、n 或 mise）。
`sudo` 时的 root PATH 不算。Ubuntu 22.04 官方源的 Node 12.22.9 太旧，不能用来
**启动**服务，但不会挡住安装。登录 CotfeaOS 会得到该 server 宿主机上的真实 shell，
身份就是启动服务的那个非 root 用户。

安装程序**不会** enable 或 start systemd。请先在本机完成首次 setup，再配置反向代理
（裁决 21）。`cotfea-server` 只听 `127.0.0.1:8081`。`cotfea-client` 默认听
`0.0.0.0:8080`；首次 setup 请打开 `http://127.0.0.1:8080`。第一次成功的
`POST /setup/admin` 会把该请求的 Origin 写成唯一允许的来源，所以顺序是：

1. 你决定启动已安装的服务的时机。
2. 打开 `http://127.0.0.1:8080`，server 地址填 `http://127.0.0.1:8081`，完成初始化。
3. 确认完成之后，才用反向代理把 server 暴露出去。

### 从 GitHub Release 安装

[`install.sh`](install.sh) 读取本仓库最新的稳定 Release，通过 HTTPS 下载本机架构的
安装包，并对照该 Release 的 `SHA256SUMS` 校验每一个实际安装的文件。不写包名时，
同时安装 `cotfea-server` 和 `cotfea-client`。有 `dpkg` 时安装 `.deb`。没有
`dpkg` 时，把 tarball 解到 `/`。这些压缩包是软件包的目录树（`/usr` 下的固定路径，
含 systemd 用户 unit），不是可搬到家目录的前缀，因此没有 `~/.local` 安装。
配置和数据稍后写到启动服务的那个用户的家目录里。

脚本不会创建 tag，也不会创建 GitHub Release。如果还没有稳定 Release，
下面的命令会失败，并说明如何本地构建。

```sh
curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh
curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- server
curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- client
```

`server` 只安装 `cotfea-server`。`client` 只安装 `cotfea-client`。两个名字都写，
或者都不写，就是安装两个包。没被选中的包不会下载，Release 里也可以没有它。
`--online`、`--local`、`--download`、`--arch` 都能带这个选择（`--server` 和
`--client` 是同一种写法）。

只下载、不安装：

```sh
./install.sh --download
./install.sh --download server
```

`--download server` 会保存 `SHA256SUMS`，以及该架构的 server `.deb` 和
`.tar.gz`，不会下载 client 的文件。

### 安装已经构建好的包

这条路径不访问 GitHub，本地构建用的就是它。目录里要有 `SHA256SUMS`。一次安装
两个包时，还要有本架构的两个 `.deb`（`cotfea-server_<version>_<arch>.deb` 和
`cotfea-client_<version>_<arch>.deb`），而且两个版本必须一致。只装一个包时，
目录里只要有那一个包，另一个可以不存在，也不会比较版本。

```sh
sudo ./install.sh --local ./dist
sudo ./install.sh ./dist amd64
sudo ./install.sh --local ./dist client
```

`server` 和 `client` 不是目录名。目录真的叫 `server` 或 `client` 时，用
`--local` 指明：

```sh
sudo ./install.sh --local server
```

不带参数时，如果 `./dist` 这个目录存在，就安装它。要改走 GitHub，加上 `--online`。
没有 `dpkg` 的机器会改用同一目录里匹配的 `.tar.gz`。

## 本期交付内容

- **两个独立 `.deb` 包**，server / client 分离：
  - `cotfea-server` —— Node API，默认仅监听 `127.0.0.1:8081`，不托管前端，不依赖 client 包
  - `cotfea-client` —— Vue3 Web 桌面，默认监听 `0.0.0.0:8080`，自带轻量静态服务与 unit，不依赖 server 包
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
| 服务 | 两个 systemd 用户服务；一个 `cotfea-service`，每条命令只带一个服务名 |
| 许可 | MIT |

> **Node.js 是运行时外部环境依赖（变更 9 / 方案 A，变更 19 收窄）**：**不**作为
> deb 依赖，**不打包进 `.deb`**，也不锁 22。启动 `systemctl --user` 的用户需要
> Node.js >= 18。Ubuntu 22.04 官方源仅 12.22.9，不能用来启动服务，但不阻挡安装。
> `node-pty` 的 `.node` 由 CI 按目标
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

打开终端即获得该 server 所在主机的命令执行能力。shell 以执行
`systemctl --user` 启动 `cotfea-server` 的同一个 Linux 用户身份运行，不做账号映射、
切换、sudo 包装或沙箱隔离。**这个用户不是 root**，服务拒绝以 root 运行。
退出登录后服务会停，除非管理员对该用户执行过 `loginctl enable-linger`；
安装程序不会代做。配置默认在 `~/.config/cotfea/config.json`，数据默认在
`~/.local/state/cotfea`。server 默认仅监听 `127.0.0.1`，反代层是网络边界，
Bearer token 是真正的鉴权边界；token **长期有效、无过期**，请按长期凭据对待。
完整权衡见 `docs/product/decisions.md`。

## 本地构建安装包

仓库已提交 `pnpm-lock.yaml`。在 Linux 上从检出目录构建：

```sh
corepack enable && pnpm -v
pnpm install --frozen-lockfile
pnpm -r build
node scripts/build.mjs --arch amd64      # 在对应机器上再构建 arm64
(cd dist && sha256sum -c SHA256SUMS)
sudo ./install.sh --local ./dist
```

这次安装不访问 GitHub，也不启用服务。用应该拥有进程的普通用户每次只启动一个服务：

```sh
cotfea-service enable --now server
cotfea-service enable --now client
```

把已经安装的一个包更新到最新已发布 Release 时，用拥有该服务的普通用户执行，不要在命令前面加 sudo：

```sh
cotfea-service update server
cotfea-service update client
```

每条命令只更新那一个包。`install.sh` 会校验该 Release 的 `SHA256SUMS`。版本已经相同则不重装、不重启；本机版本比已发布更新则不降级。否则 `update` 会请求 sudo 写入 `/usr`（这时可能要输入密码），然后重载用户 manager，并只重启那一个服务。它不会 enable，也不会 enable-linger。没有 `~/.local` 安装。

然后打开 `http://127.0.0.1:8080`，先完成本机 setup，再加反向代理。发布是另一步：
推送 `v*` tag，或手动运行 Release workflow。pull request 不会发布 Release。

## 许可

MIT。见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。

CotfeaOS 与 fnOS / 飞牛没有官方隶属或背书关系。
