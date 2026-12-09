# CotfeaOS 需求基线 v3.1（已定稿 2026-11-27）

> 本文件是唯一需求事实源。任何变更必须同步 [changelog.md](changelog.md) 与受影响分册。
> **状态：已定稿**。用户「可以，动手吧」解除实现暂停，交付流水线重新运行；
> 标 【待确认】 处为实现期 / 后续迭代开放项，不阻塞本期骨架。
> 变更 8 的 7 条决策与遗留 2 项已按变更 9 全部定稿，见 §11。

## 1. 项目定义与成功标准

**一句话定义**：CotfeaOS 是面向自建 NAS / 家庭服务器 Linux 用户的开源
Web 桌面 / NAS 管理框架，形态参照飞牛 fnOS，本期只交付最简可安装骨架。

**本期成功标准（可度量）**：干净目标机装好两个 deb 并手动起服务后，浏览器打开
client(:8080) → 首次填写 server 地址 → 未初始化的 server 强制创建管理员 →
用该账号跨域登录 → 进入桌面壳 → 刷新不掉线 → 同时打开 ≥2 个窗口，拖拽移动 /
层级 / 焦点 / 三按钮（含最小化后从任务栏恢复）真实生效 →
打开终端窗口执行真实 shell 命令并得到真实输出 → 登出回登录页。
除首次填地址外 0 条手工改配置；未初始化 / 未登录状态下该 server
0 个可返回数据的 `/api/*`；连接层、凭证、API 契约按 `serverId` 键控、无单实例硬编码。

## 2. 交付形态

| 项 | 值 |
|---|---|
| 目标系统 | Debian 12+ / Ubuntu 22.04+，amd64 / arm64 |
| 交付物 | 两个独立 deb 安装包 + 独立 tar.gz + `SHA256SUMS` |
| 服务形态 | systemd **用户服务**（`systemctl --user`，两包各带 unit），`cotfea-service` helper |
| release | GitHub Actions，参照 `AgentsRepos/mingle-cli`（tag 触发 + matrix 双架构 + publish 汇总校验和） |
| 不涉及 | 大模型 / 智能体、Docker 化 |

## 3. 仓库与文档形态

**文档语言约定（2026-11-27 确认，三层分开，不得混用）**：

| 层级 | 位置 | 约定 |
|---|---|---|
| 产品文档 | `docs/product/`（本目录） | **统一中文**，不做双语切换；`README.md` 即中文主索引，不另设 `README.zh-CN.md` |
| 项目根文档 | 仓库根 `README.md` / `README.zh-CN.md` | **英文默认、可切换中文**：`README.md` 英文默认，`README.zh-CN.md` 中文，顶部放 `English · 简体中文` 切换，参照 `AgentsRepos/mingle-cli` 形式 |
| 组件工程文档 | `apps/*/README.md` + `README.zh-CN.md` | 沿用双语（各组件独立工程自带），与根文档同形式 |

- **monorepo，单仓内独立工程目录**（不做 git submodule）：根仓一个 git 仓；
  `apps/` 下每个组件是完整独立工程——独立 `package.json`、独立
  `README.md` + `README.zh-CN.md`、独立源码、可单独构建。
- 根仓：`package.json`(private + workspaces)、`pnpm-workspace.yaml`
  (pnpm 10 + corepack)、`Taskfile.yml`、`README.md`(英文默认) +
  `README.zh-CN.md`(中文，顶部 `English · 简体中文` 切换)、`LICENSE`(MIT)、
  `NOTICE`、`install.sh`、`packaging/`、`.github/workflows/{ci.yml,release.yml}`、
  `scripts/`、`docs/product/`（本目录，统一中文）。
- 根文档已创建（`README.md` 英文默认 + `README.zh-CN.md` 中文），描述项目说明、
  本期范围、技术栈、仓库结构、安全须知与 Linux 验证步骤。
- 本期三个独立工程：`apps/server`（Node API）、`apps/client`
  （Vue3 + TS + Vite 8 桌面壳；上一选型 Vite 6）、`apps/terminal`（终端，本期首个真实组件、
  组件接入契约参考实现）。
- 后续组件 `apps/{settings,files,downloads,app-manager}` 本期**仅占位图标**，
  不建业务代码。【待确认：是否仅图标配置占位、连目录都不建】

## 4. 两个安装包（server / client 分离）

| 包 | 内容 | 端口 | unit |
|---|---|---|---|
| `cotfea-server.deb` | Node API（只出 `/api/*`，**不托管前端**）、systemd **用户** unit、`cotfea-service` helper。配置与数据在**启动该服务的用户**目录：`$XDG_CONFIG_HOME/cotfea/config.json`（默认 `~/.config/cotfea/config.json`）、`$XDG_STATE_HOME/cotfea`（默认 `~/.local/state/cotfea`） | **默认仅绑 `127.0.0.1:8081`**（绑定地址可配；对外由使用者自行反代，见 §11） | `/usr/lib/systemd/user/cotfea-server.service` |
| `cotfea-client.deb` | `/usr/share/cotfea-client` 静态产物 + **自带轻量静态服务** + 自带 systemd **用户** unit，不含业务逻辑 | :8080 | `/usr/lib/systemd/user/cotfea-client.service` |

- 前后端分离部署；浏览器从 client 页面**跨域**调用 server API。
- 两包都是 **systemd 用户服务**。谁执行 `systemctl --user`，进程和终端里的 shell 就是谁，并且**不是 root**。不创建 `cotfea` 系统账号，unit 里没有 `User=`。安装者的身份不等于运行身份（变更 18 / 裁决 30）。
- 两包 `postinst` 只对**已经在跑的用户 manager** 做 `systemctl --user daemon-reload`，**不自动 enable / start**，也**不**执行 `loginctl enable-linger`。退出登录后是否继续跑，由管理员自行 `loginctl enable-linger <用户>`。
- **安装不依赖 Node.js**，deb **不** `Depends: nodejs`。Node.js >= 18 仍是外部环境、不打包、不锁 22；它由启动服务的那个用户提供（PATH、nvm、fnm、volta、asdf、nodenv、n、mise）。sudo 安装时往往看不到这份 Node（变更 19 / 裁决 31；mise 见变更 21 / 裁决 32）。
- `cotfea-service` 是唯一的管理命令，同时管 server 和 client。除 `daemon-reload` 外，每条命令必须带且只带一个服务名：`cotfea-service start server`、`cotfea-service enable --now client`、`cotfea-service update server`。省略服务名或一次写两个名字都会报错，不会默认操作两个。`enable` / `disable` 可以带 `--now`，仍然只动那一个。`update` 只更新被点名的那一个包，成功后只重载用户 manager 并 restart 那一个服务，不 enable。`run` 由 systemd `ExecStart` 前台调用，不 fork。细则见 §16。

## 5. 每 server 独立登录与多 server 预留

- **每 server 各自独立登录**：每台 server 独立账号库、独立初始化管理员、
  独立会话；登录 UI 在 client 侧，请求打到目标 server 的
  `/api/_core/v1/auth/login`；**不做统一账号 / SSO**。
- client 按 `serverId` 隔离保存各 server 凭证；切换 server 使用该 server 自己的登录态。
- **本期仅架构预留**：只连 1 台 server（地址来自配置 / 首次填写），但连接层、
  凭证存储、API 契约按 `serverId` 键控、不写死单实例；**不做** server 列表 / 切换 UI。
- 认证：Bearer token（**长期有效、无过期 / 无刷新**，仅登出或删账号失效；server
  持久化到数据目录，重启后仍有效；server 侧建议只存 **token 的 SHA-256 指纹**
  而非明文，校验时比对指纹）+ **开箱即用的来源校验**（装完起服务后除首次在
  页面填 server 地址外 0 条手工改配置；**不得要求用户手工编辑 CORS 白名单文件**；
  机制 = 首次 `POST /setup/admin` 成功时把该请求 Origin 写入
  该用户状态目录下的 `origins.json`（默认 `~/.local/state/cotfea/origins.json`）并锁定为唯一白名单项，见 §11.3 与裁决 21）；
  token 不进 URL；CSP 缓解 XSS。
- **未初始化期公开端点白名单**：`/api/_core/v1/setup/status`、
  `/api/_core/v1/setup/admin`、`/api/_core/v1/meta`（只读 / setup 相关，
  不含业务数据）；其余 `/api/*`（含 WS）全拒。`OPTIONS` 预检在该窗口期放行
  任意 Origin，初始化后受白名单约束。
  - 作废口径：旧版「CORS 白名单默认拒绝任意来源，需显式配置 client 地址」与
    §1 成功标准「0 条手工改配置」直接冲突，已由变更 8 第 7 条推翻。

## 6. 本期 MVP（In Scope）

> **实现状态（用户 2026-11-27 确认，变更 12 修订）**：**窗口与终端均为本期必须
> 落地的实现项** ——「本期 窗口 和 终端 是需要实现的」。二者不是占位、不是
> 后续迭代、不是只做契约骨架：
> - **窗口**：须交付可运行的**完整桌面窗口系统** WindowManager（实例注册表 +
>   四态状态机 + 拖拽移动 + 层级 / 焦点 + 三按钮真实生效 + 任务栏 / 最小化恢复），
>   见第 4 项。变更 12 已作废旧「基础多窗口」裁剪。
> - **终端**：`apps/terminal` 须交付可运行的真实 shell 组件（client 侧 xterm.js
>   窗口 + server 侧 PTY/WS 端点），见第 5 项。
> - 本期「占位」仅限后续四组件（系统设置 / 文件管理 / 下载管理 / 应用管理）
>   的**桌面图标**，且第 4 项中的 4 个占位图标本身仍需可见可点。

1. **首次初始化**：server 无用户时强制 `/setup` 创建管理员（用户名 + 密码哈希，
   禁明文）；未初始化时除 setup 相关接口外 `/api/*` 全拒；每台 server 独立初始化；
   重复初始化防护。
2. **登录**：用户名 + 密码；错误密码不泄露账号是否存在。
3. **会话**：token 长期有效、刷新不掉线、登出失效、未登录拦截（见 §5、§11）。
4. **完整桌面窗口系统**：顶栏（时间 / 用户菜单 / 登出）、**任务栏 / Dock**
   （窗口按钮 + 最小化恢复入口）、壁纸、4 个占位图标（点击「即将上线」）。
   支持**同时打开多个窗口**，且每个窗口可：
   - **拖拽移动**：按住标题栏拖动改变 `x/y`；
   - **层级 / 焦点**：点击即置顶并成为活动窗口，`activeId` + 递增 z-index，
     焦点态视觉可见；
   - **三按钮真实生效**：最大化 / 最小化 / 关闭；最小化后可从任务栏恢复，
     最大化可按 `prevRect` 还原；仅 `closed` 销毁实例。
   四态状态机 `normal / maximized / minimized / closed`、实例注册表、`activeId`、
   z-index、`prevRect` / `prevState` 归 client 侧框架层 WindowManager 统一持有；
   组件只读 `ctx.window`，不得自管层级 / 焦点。拖拽期用 DOM
   `transform: translate3d()` + `rAF` 节流、`mouseup` 一次性提交 `x/y`，
   不把逐帧坐标写入 Pinia；最小化用 `v-show` 保留实例（xterm.js / WS 不因此断开），
   仅 `closed` 触发 `unmount()`。窗口实例注册表仅内存、不落盘。
5. **终端组件 `apps/terminal`**：桌面图标点击打开终端窗口；**真实 shell**，
   可使用系统内完整 shell（bash / fish）；client 侧 xterm.js 窗口 +
   server 侧 PTY / WebSocket 服务；作为组件接入契约的**双侧**参考实现。
6. **服务化与 release**（见 §2、§4）。
7. **仓库与产品文档形态**（见 §3）。

## 7. 终端（真实 shell）细则

| 项 | 值 |
|---|---|
| 能力 | 交互式真实 shell，返回该 shell 的真实输出与退出码 / 提示符 |
| shell | **固定 bash + 配置文件可改**；本期 UI 不露出选择器 |
| 运行身份 | **谁用 `systemctl --user` 启动 server，shell 就是那个 Linux 用户，且不是 root**；不做账号映射 / 切换 / sudo 包装 / 沙箱。应用内管理员账号与 Linux 系统账号解耦，只用于登录鉴权 |
| 技术路径 | `node-pty`（或同类）+ WebSocket；原生模块由 CI 按目标 Node 大版本 × amd64 / arm64 编译并随对应 deb 携带 `.node`（变更 9 / 方案 A 已定稿，见 §11.2） |
| WS 鉴权 | 建连后**首帧认证消息**，不用一次性 ticket；token 不进 URL / query / 日志；**未登录者无法获得可用终端会话**——首帧认证失败即关闭 WS、不创建 PTY、无 shell 输出（裁决 20 修正了旧「非 101」措辞）；断网靠 WS ping/pong 探活判定断连并杀 PTY（裁决 22） |
| 生命周期 | **关窗即杀**：窗口 close / WS 断连 / 页面刷新 / 网络中断 → 立即 kill PTY **进程组**（含其子进程），确保无孤儿；**不设空闲超时、不设延迟宽限、不做兜底回收线程**（变更 8 第 3 条） |
| 安全 | **本期不引入终端安全增强策略**（变更 8 第 4 条「目前不做这方面的考量」）：不做命令白 / 黑名单、不做命令审计日志、不设空闲超时回收、不设并发 PTY 上限。仅保留必要鉴权边界：未登录 WS 握手拒绝、首帧 token 认证、Origin 校验、token 不进 URL、关窗即杀 |
| 多 server | 终端连当前选中 server 的 shell，切 server 不复用终端会话 |
| 契约 | PTY / WS 端点落在 `/api/*` 下，纳入开箱即用来源校验、Bearer 鉴权、未登录拦截与 `serverId` 键控 |

## 8. 明确不做（Out of Scope）

- 系统设置 / 文件管理 / 下载管理 / 应用管理 的**业务逻辑**（本期仅占位图标）
- **窗口布局持久化**（跨刷新 / 服务重启保留窗口位置、尺寸、层级）：窗口实例
  注册表仅内存、不落盘。变更 12 后，拖拽 / 层级 / 焦点 / 任务栏恢复已纳入本期
- 多 server 列表 / 切换 UI、SSO / 统一账号、同机多实例
- Docker 化、大模型 / 智能体
- **前端伪终端**（已被真实 shell 取代）、预设命令回显
- **命令白 / 黑名单、命令审计日志、空闲超时回收、并发 PTY 上限**（变更 8 第 4 条）

## 9. 默认待复核（不回复即冻结）

> 变更 8 已定稿的项在表内标「已确认」，其余仍按默认值冻结；七条决策的完整
> 口径与第 5 条的技术分析见 §11。

| # | 项 | 默认值 / 结论 |
|---|---|---|
| 1 | systemd 运行身份 | **已确认（变更 18 / 裁决 30，取代原先的 `User=cotfea`）**：systemd 用户服务。谁执行 `systemctl --user`，进程和 shell 就是谁，且不是 root |
| 2 | 本地存储 | **已确认（变更 9 / 方案 A）**：纯 JS 原子 JSON（`writeFile` + `rename` + `init.lock` O_EXCL），不用 SQLite / `node:sqlite`，见 §11 |
| 3 | 密码哈希 | `scrypt`（Node 内置 `crypto`，零额外依赖） |
| 4 | 后端框架 | **Hono on Node**（TS，`@hono/node-server` 1.x + `@hono/node-ws` / `ws`）；**上一选型 Fastify 4**。否决 NestJS（体积 / 启动）、Express（缺内建校验）。不用 `@hono/node-server` 2.x（要求 Node ≥ 20，与「运行时 Node >= 18、不锁 22」冲突） |
| 5 | 窗口状态管理 | Pinia + 框架层自研 WindowManager；状态（含 `x/y`、`activeId`、z-index、`prevRect` / `prevState`）归框架层，组件只读 `ctx.window`、不得自管层级 / 焦点（变更 12） |
| 6 | 打包 | `scripts/build.mjs` + `dpkg-deb --build`；否决 fpm / electron-builder |
| 7 | 终端判定命令集 | `echo` / `whoami` / `pwd` / `date` 四条最小集 |
| 8 | 审计字段 | **已确认（变更 8-4）**：本期不做命令审计日志，本项作废 |
| 9 | 终端窗口 | 可多开，重复点击新建实例 |
| 10 | 命令名 / 许可 | `cotfea` / MIT |
| 11 | 文档语言（已确认） | 产品文档统一中文；项目根文档英文默认 + 中文切换；组件工程文档双语 |
| 12 | 文档 CI 检查 | 暂不强制，仅约定 |
| 13 | purge 数据 | 建议保留 server 数据目录（不再特指 SQLite） |
| 14 | Bearer token 生命周期 | **已确认（变更 8-2）**：长期有效、无过期 / 刷新、重启保持、仅登出或删账号失效 |
| 15 | PTY 生命周期 | **已确认（变更 8-3）**：关窗即杀进程组，无超时阈值 / 兜底 |
| 16 | server 监听与对外暴露 | **已确认（变更 8-6）**：默认 `127.0.0.1:8081`，使用者自行反代 |
| 17 | CORS / 来源校验 | **已确认（变更 8-7 + 9）**：开箱即用，0 手工改配置；具体机制交架构侧实现期选型（见 §11.3） |
| 18 | Node 运行时定位 | **已确认（变更 9 / 方案 A，并由变更 19 / 裁决 31 修正安装依赖）**：Node 仍是外部环境、不 vendor、不锁 22；**deb 不再 `Depends: nodejs`**。安装不需要 Node。启动用户的环境里要有 Node >= 18。`.node` 由 CI 按目标版本编译，见 §11.2 与 §14 |

## 10. 环境限制（如实标注）

本机运行时无法启动外部进程（Bash `0xC0000005`；PowerShell 启动原生进程
`AccessViolationException`），文档与骨架只能落盘，`npm install` / 构建 / 测试
**无法在本机实跑验证**。Linux 侧逐步验证命令在交付方案与根 README 中补齐。

## 11. 变更 8 / 9：动手前 7 条决策与基线定稿（2026-11-27）

> 用户针对「动手之前有哪些问题需要决策」给出 7 条答复；随后「可以，动手吧」
> 采纳推荐**方案 A**、把开箱即用机制交架构侧，并**解除实现暂停**。
> **本节为 v3.1 已定稿口径**；此前所有【待拍板】字样以变更 9 为准。

### 11.1 七条决策的落地口径

| # | 用户原话 | 落地口径 |
|---|---|---|
| 1 | 非 root 就可以 | **变更 18 纠正**：不是专用系统账号 `cotfea`。谁用 `systemctl --user` 启动，进程和 shell 就是谁，并且不是 root。详见 §13 |
| 2 | 先不增加复杂度，没有有效期，或者长期有效 | Bearer token **长期有效**：无过期时间、无刷新、无自动失效；仅登出（删会话）或删除账号时失效；server 持久化 token 到数据目录，**服务重启后仍有效**；不做 token 轮换 / 黑名单 |
| 3 | 关窗就杀 | 关窗 / WS 断连 / 页面刷新 / 网络中断 → **立即终止 PTY 进程组**，`kill` 进程组而非仅 shell 进程以确保无孤儿；**不设空闲超时、不设延迟宽限、不做兜底回收线程** |
| 4 | 目前不做这方面的考量 | 本期**不引入终端安全增强策略**：命令白 / 黑名单、命令审计日志、空闲超时回收、并发 PTY 上限**全部不做**。仅保留必要鉴权边界（未登录 WS 握手拒绝、首帧 token 认证、Origin 校验、token 不进 URL、关窗即杀）。AC-21 相应作废 |
| 5 | node 为什么要锁定 22？另外 node 不是外部环境吗？打包会把 node 打进去吗? | **质疑成立 → 变更 9 已按方案 A 定稿**，见 §11.2 |
| 6 | 127.0.0.1 吧，使用者自行反代 | server 默认**仅监听 `127.0.0.1:8081`**，不直接暴露局域网；对外访问由使用者自行配置反向代理；绑定地址可配 |
| 7 | 开箱即用 | 装完两包、起服务后，**除首次在页面填写 server 地址外 0 条手工改配置**即可走通全流程；CORS 不得要求用户手工编辑白名单文件。与 §1 成功标准一致，原「默认拒绝任意来源、需显式配置 client 地址」作废 |

### 11.2 第 5 条：Node 运行时定位（已定稿：方案 A）

**「锁 22」不是项目刚需，是两个技术选择的副作用**：

1. `node:sqlite` 是 Node **v22.5.0** 才加入的内置模块，且长期处于实验性
   （v22.13.0 / v23.4.0 起才免 `--experimental-sqlite` flag，v25.7.0 才进入
   Release Candidate）；低于 22.5 完全没有该模块 → 想用内置 SQLite 就得要求
   Node ≥ 22.5。
2. `node-pty` 是 C++ 原生模块，编译产物 `.node` 与 Node ABI 绑定；deb 内预编译
   的二进制必须与运行时 Node 大版本一致 → 需要固定一个构建期 Node 版本。

**「Node 是不是外部环境」——两种都成立，取决于打包策略**（旧 README 待确认
清单 #12 未定项）：

| 策略 | 说明 | 与本项目的冲突 |
|---|---|---|
| **外部环境**（`Depends: nodejs`） | deb 只打自己的代码，符合发行版惯例、包最小 | Debian 12 官方源 `nodejs` 是 **18.19.0**、Ubuntu 22.04 是 **12.22.9**，都远低于 22.5 → `node:sqlite` 直接不可用；且 `node-pty` 的 `.node` 要跟着系统 Node 大版本走，一个 deb 无法同时匹配不同发行版的 Node |
| **vendor 进包**（旧默认，已作废） | 版本与 ABI 完全可控、`node:sqlite` 能用 | 两个包各 +~30MB，且与「外部环境」直觉冲突 |

**「打包会把 node 打进去吗」——旧文档默认写的是「会」（两包各 vendor 一份
Node 22）**，该默认已被质疑推翻。

**定稿（变更 9，方案 A）**：本期账号库只有 1 个管理员（用户名 + scrypt 哈希 +
salt）、只在初始化时写一次，SQLite 属过度设计 → 账号库退回**纯 JS 原子 JSON
文件**（`writeFile` + `rename` 原子替换，配 `init.lock` O_EXCL 并发锁）→
不挑 Node 版本 → **Node 作外部环境，不 vendor Node、不锁 22、不用 `node:sqlite`**。
**变更 19 / 裁决 31** 进一步去掉 deb 的 `Depends: nodejs`：安装不检查、不依赖
系统 nodejs 包；Node >= 18 在 `systemctl --user` 启动时从该用户环境解析。
唯一剩下的原生依赖 `node-pty` 由 CI 按
目标 Node 大版本 × amd64/arm64 编译 `.node` 并随对应 deb 携带。

| 方案 | 内容 | 处置 |
|---|---|---|
| **A（已采纳，安装依赖由裁决 31 收窄）** | Node 外部环境 + 纯 JS 原子 JSON 账号库 + `node-pty` 由 CI 按目标 Node 大版本编译；**不打包 Node**。deb **不再** `Depends: nodejs` | ✅ **定稿**（运行时仍要 Node >= 18，见 §14） |
| B | Node 外部环境，但要求用户先按 NodeSource 装 Node 22，保留 `node:sqlite` | ❌ 作废：多一步手工装 Node，违背开箱即用 |
| C | vendor Node 22 进包（旧默认），保留 `node:sqlite` | ❌ 作废：包体积 +30MB×2，与「外部环境」冲突 |

> **已知限制（如实标注，不隐瞒）**：Debian 12 官方源 Node 18.19.0 满足 `>= 18`；
> Ubuntu 22.04 官方源仅 12.22.9 **不满足** → 该平台需先启用 NodeSource 装
> Node ≥ 18（或改用 Ubuntu 24.04）。这是**运行时前提依赖**，不计入「0 改配置」。
> `node-pty` 是否基于 N-API（跨 Node 大版本 ABI 稳定）由架构侧核实后定 CI 编译矩阵。

### 11.3 第 7 条「开箱即用」的机制边界（已交架构侧）

- 约束：装完起服务后 0 改配置（除首次在页面填 server 地址）；CORS 不得要求
  用户手工编辑白名单文件。**变更 9 定稿：具体机制交架构侧实现期选型**，须满足
  上述硬约束。
- 候选机制：
  (a) server 默认放行与自身同主机的 client 常见来源（`localhost` /
  `127.0.0.1:8080` 及反代后的 origin）；
  (b) client 轻静态服务对 `/api/*` 做同源反代，彻底消除跨域；
  (c) 首次 setup 时登记 client origin 并持久化白名单。
- 无论哪种，**Bearer token 始终是真正的鉴权边界**；server 仅听 `127.0.0.1`，
  反代层是网络边界。

### 11.4 解除暂停后的交付节奏

用户「可以，动手吧」解除暂停后，交付流水线重跑：

1. **Phase 1**：场景侧 / 架构侧按 v3.1 基线重做定稿产出（旧 v1/v2 稿作废）。
2. **Phase 2**（主理人）：合成《项目交付方案》。
3. **Phase 3**：落盘可运行骨架 —— `apps/{server,client,terminal}` 三独立工程、
   `packaging/{server,client}/`、`scripts/build.mjs`、`.github/workflows/
   {ci,release}.yml`、根仓编排文件（已起 `LICENSE` / `NOTICE` / `.gitignore` /
   `pnpm-workspace.yaml` / `package.json`）。
4. **Phase 4**：静态验证 + Linux 侧验证步骤（本机无法实跑，CI 为实际验证入口）。

> **流水线状态注记（变更 12 时）**：用户「稍微停一下」后 Phase 3 保持暂停，
> 3 个实现 worker 已取消且无文件落盘；变更 12 仅同步文档、不重启实现。

## 12. 变更 12：窗口系统范围纠正（2026-11-27）

> 用户原话：「多窗口 是有 拖拽移动 层级 焦点的啊，有最小化 和 层级 所以
> 任务栏 恢复 应该也是有的」。这是对「基础多窗口」裁剪的**范围纠正**，
> 不是新增需求：既有「最小化 + 层级」却无恢复入口，窗口会永久丢失，逻辑不自洽。

### 12.1 作废与纳入

| 项 | 旧口径（作废） | 新口径（本期实现） |
|---|---|---|
| 拖拽移动 | 不做 | **实现**：标题栏拖拽改变 `x/y` |
| 层级 / 焦点 | 不做 | **实现**：点击置顶、`activeId` + 递增 z-index、焦点态可见 |
| 任务栏 / 最小化恢复 | 不做，最小化后隐藏即终态 | **实现**：任务栏 / Dock 列出窗口，点击恢复 `prevState` / `prevRect`，不新建实例 |
| 三按钮 / 四态 | 实现 | 保留，且最小化不再等于「丢失」 |
| 状态主权 | 归框架层 WindowManager | **保留**：组件只读 `ctx.window`，不得自管层级 / 焦点 |
| 窗口布局持久化 | 混在「不做的窗口能力」里 | 明确为**后续增强项**（注册表仅内存、不落盘） |

### 12.2 实现约束（Vue3 适配）

Vue3 适合大画幅可拖拽窗口；风险在拖拽期状态与渲染策略，不在框架本身：

- 拖拽期不把逐帧 `x/y` 写入 Pinia，用 DOM `transform: translate3d()` +
  `requestAnimationFrame` 节流，`mouseup` 一次性提交 `x/y` 到注册表。
- 最小化用 `v-show` 保留组件实例（xterm.js 实例与 WS 连接不因此销毁），
  仅 `closed` 触发 `unmount()` 并走关窗即杀 PTY（§7）。
- `activeId` 与单调递增 z-index 由 WindowManager 统一维护；`prevRect` / `prevState`
  在最大化 / 最小化前快照，供还原使用。
- 任务栏恢复是「最小化」的逆操作，不新建实例；点击已聚焦窗口可再次最小化。
- 第三方库最多借手势层，不接管窗口状态主权。

### 12.3 同步影响

- 验收：AC-12 / AC-13 扩为可判定窗口能力并新增层级 / 焦点 / 恢复判定（**不重编
  AC 编号**，沿用裁决 19）；通过标准把窗口能力列为可运行实现验收。
- 交付方案：`delivery-plan.md` §3.5 补窗口能力表与 Vue 适配结论，§8 明确未来
  Phase 3 `impl-client` worker prompt 必须包含上述四项能力。
- 流水线：**本次仅同步文档，实现流水线仍按用户「稍微停一下」保持暂停**，
  不重启 Phase 3、不 spawn 新 worker。

## 13. 变更 18：systemd 用户服务（2026-12-02）

用户纠正「非 root 就可以」的落地方式。原先把它定成系统 unit 的 `User=cotfea`
并创建专用系统账号。现改为 **systemd 用户服务**：

| 项 | 口径 |
|---|---|
| unit 位置 | `/usr/lib/systemd/user/cotfea-server.service`、`cotfea-client.service` |
| 运行身份 | 谁执行 `systemctl --user`，Node 进程和终端 shell 就是谁 |
| 不是 root | unit 不写 `User=` / `Group=`；uid 0 直接退出 78，并且 `RestartPreventExitStatus=78`，避免重启打转 |
| 不是安装者 | 用 sudo 装包的人不是运行身份。安装可以写系统目录，启动不需要 root |
| 配置 | `$XDG_CONFIG_HOME/cotfea/config.json`，默认 `~/.config/cotfea/config.json`。缺省时首次启动写入，不含写死的数据目录 |
| 数据 | `$XDG_STATE_HOME/cotfea`，默认 `~/.local/state/cotfea`（账号库、会话指纹、`origins.json`）。systemd 的 `StateDirectory=cotfea` / `ConfigurationDirectory=cotfea` 与此一致 |
| helper | 一个 `cotfea-service` 管两个服务。`start`/`stop`/`restart`/`status`/`enable`/`disable`/`run`/`env`/`update` 必须带且只带 `server` 或 `client`。`daemon-reload` 不带服务名。日常命令只调用 `systemctl --user`，拒绝 root，不 enable-linger。`update` 见 §16 |
| linger | 文档说明 `loginctl enable-linger <用户>`。安装脚本和 postinst **不**替用户开启 |
| 监听 | 不变。server `127.0.0.1:8081`，client 默认 `0.0.0.0:8080` |
| 同机端口 | `127.0.0.1:8081` 只能有一个监听者。另一位用户再起一份会失败，直到前一份停下。两人的账号库互不共享 |

`ProtectSystem=strict` 仍在。server 的 `ReadWritePaths=%h` 让这个用户的家目录可写，这样终端才是这个人的 shell。自定义的 XDG 目录如果落在家目录外面，需要自己加 drop-in。

## 14. 变更 19：安装不依赖 Node.js（2026-12-02）

Node 仍是**运行时**外部依赖（>= 18），不打进 deb，不锁 22。它不再是安装前提：

- `install.sh` 只用 shell。在线安装用 awk 读 GitHub Release JSON，不调用 `node`。
- 安装前不检查 Node，缺 Node 也不失败。
- 两个 deb **不再** `Depends: nodejs (>= 18)`。没有系统 nodejs 包时 `dpkg -i` 仍然成功。
- 启动时由 `cotfea-service run <server|client>` 在**该用户**的环境里找 Node >= 18。顺序是 `COTFEA_NODE`、nvm / fnm / volta / asdf / nodenv / n / mise 的默认版本、这些版本管理器里其他 >= 18 的安装，最后才是当前 PATH 上的 `node`。systemd 用户服务的默认 PATH 已包含 `/usr/local/bin` 与 `/usr/bin`，因此系统 Node 仍找得到，但不会盖住用户自己的 nvm/fnm/mise。找到后把它的目录放进 PATH，终端里也能用到同一份 `node`。mise 的目录规则见 §15。
- root 的 PATH 不参与。`sudo systemctl --user` 会被拒绝。
- Ubuntu 22.04 官方源 Node 12.22.9 不再挡住安装。那个用户若没有 Node >= 18，服务启动时会失败并说明原因。这是启动前提，不是安装步骤，也不算「改配置」。

## 15. 变更 21：启动时自己找到 mise 的 Node（2026-12-03）

systemd 用户服务不加载交互 shell 的 PATH。mise 把 Node 放在数据目录里，不在默认 PATH 上，所以只搜 nvm / fnm / volta / asdf / nodenv / n 时，mise 用户的 `cotfea-server` / `cotfea-client` 会在几十毫秒内以退出码 78 失败。`COTFEA_NODE` 仍可作为显式覆盖，但不再是 mise 用户的必要步骤，也不需要为这件事写 systemd drop-in。

查找仍不执行 `mise`，也不读取用户的 shell 配置。只用安装目录里的真实二进制：

- 数据目录：`MISE_DATA_DIR`，否则 `$XDG_DATA_HOME/mise`，否则 `~/.local/share/mise`。变量已设置但目录不存在时，再试下一处。
- 安装根：目录存在的 `MISE_INSTALLS_DIR`，否则 `<数据目录>/installs`。Node 在 `node/<版本>/bin/node`。
- 有可用的 `node/latest` 链接（mise 指向当前安装的别名，且该 Node >= 18）就用它。没有，或它低于 18，就在已安装版本里取 >= 18 的最新一个。
- 不使用 `shims/node`。那个 shim 要再调用 `mise`，而 systemd 用户会话的 PATH 里通常没有 `mise`。

顺序不变：`COTFEA_NODE` 优先，设了但不可用时不回退；已有版本管理器的默认版本仍排在 mise 之前；用户自己的安装仍优先于 PATH 上的系统 Node。软件版本保持 `0.2.0`，`API_VERSION` 仍是 `v1`。

## 16. 变更 22：`cotfea-service update`（2026-12-03）

已安装的包可以用 `cotfea-service` 更新到最新已发布的 GitHub Release，不必再手写 `curl | sh` 作为唯一升级方式。

- `cotfea-service update server` 只看已安装的 `cotfea-server`，`cotfea-service update client` 只看 `cotfea-client`。省略服务名，或一次写两个名字，都是错误，不会同时更新两个包。
- 已发布标签来自 `install.sh --print-latest`。这个开关只打印最新稳定 Release 的 tag，不安装、不要求 root、也不读取本地目录。安装脚本仍是纯 shell，不调用 Node。
- 版本相同：不重装、不重启。本地版本比已发布更新：不降级、不重启。更旧，或这个包还没安装：用 `install.sh --online <server|client>` 只装那一个包，并校验该 Release 的 `SHA256SUMS`。
- 包装在 `/usr`。没有家目录安装。日常命令仍然拒绝 root（退出码 78），不要用 sudo 去跑 `cotfea-service`。`update` 在普通用户下若要写 `/usr`，会先说明可能要密码，再自己调用 sudo 跑 `install.sh`。没有 sudo，或 sudo 失败，就停，不改成家目录安装。若 `update` 自己是 root，则直接跑 `install.sh`，成功后不调用 `systemctl --user`，只提示用普通用户执行 `daemon-reload` 和 `restart`。
- 安装成功且当前不是 root 时，才 `daemon-reload`，并只 restart 那一个服务。不 enable，不 enable-linger。
- 读不到 `dpkg-query`，或版本号无法比较时，不猜测、不安装、不重启。软件版本保持 `0.2.0`，`API_VERSION` 仍是 `v1`。
