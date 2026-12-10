# 验收标准（AC-1 ~ AC-21）

> **来源**：主理人按**裁决 19**（不重编 AC 编号）合并场景侧 v3 定稿的实质判定
> 内容到现有 AC-1 ~ AC-21 体系，并按裁决 20 / 22 修正 AC-19 / AC-18、
> 按**裁决 24（变更 12）**把窗口拖拽 / 层级 / 焦点 / 任务栏恢复并入 AC-12 / AC-13。
> **AC-14 作废**（伪终端已被真实 shell 取代）、**AC-21 作废**（变更 8 第 4 条：
> 本期不做命令审计日志）。每条须可判定通过 / 失败（Given / When / Then）。
> 状态：基线 v3.1 已定稿（含变更 12 窗口范围纠正）。

| # | 场景 | 判定条件 |
|---|---|---|
| AC-1 双包安装 | Given 干净 Debian 12+ / Ubuntu 22.04+（amd64 / arm64）与 release 产物，**可以没有系统 nodejs 包**；When 分别 `dpkg -i` 两 deb | Then 各退出码 0；server 含 Node API（仅 `/api/*`）+ `/usr/lib/systemd/user/cotfea-server.service` + `cotfea-service`（`run`/`start`/`stop`/`restart`/`status`/`enable`/`disable`/`daemon-reload`/`env`/`update`，除 reload 外必须且只能带一个服务名）+ 按 `process.versions.modules` 加载的 `.node`；client 含 `/usr/share/cotfea-client` 静态产物 + `/usr/lib/systemd/user/cotfea-client.service`；两包**不** `Depends: nodejs`、**不含 vendor Node**、不创建 `cotfea` 系统账号、不安装 `/etc/cotfea` 或 `/var/lib/cotfea`；`postinst` 仅对已运行的用户 manager 做 `systemctl --user daemon-reload`、不 enable / start、不 enable-linger；装后两 unit 非 enabled / 非 running，unit **无 `User=`** |
| AC-2 双包卸载与产物校验 | Given 两包已装；When `dpkg -r` / `purge` 两包 | Then 各退出码 0、两包文件分别移除；release 含 amd64 / arm64 各 2 个 `.deb` + tarball（共 4 个 artifact）+ `SHA256SUMS`，`sha256sum -c SHA256SUMS` 通过；每 arch 的 server deb 内含 Node 18/20/22/26 四个 ABI 变体 `.node`（裁决 23） |
| AC-3 首次初始化强制（每 server） | Given 全新 server 已起、该 server 库内无用户；When 经 client 调该 server 任意非 setup 的 `/api/*` | Then 全部非 2xx 且不泄露数据，UI 导向该 server 的 `/setup`。**未初始化期公开白名单仅** `/api/_core/v1/setup/status`、`/setup/admin`、`/meta`（只读 / setup 相关）；其余含 WS 全拒（裁决 23） |
| AC-4 建管理员与密码安全 | Given 在 `/setup`；When 提交合法用户名 + 密码 | Then 创建成功；账号库为**纯 JS 原子 JSON**（临时文件 → `fsync` → `renameSync`）、`init.lock` 以 `O_EXCL` 独占创建 + 写前二次校验；密码为 `scrypt`（随机 16B salt、N=16384/r=8/p=1）哈希、库文件内 grep 不到明文；账号只入该 server 自己的库 |
| AC-5 重复初始化防护 | Given 该 server 已有管理员；When 再访 `/setup` 或重放创建请求 | Then 拒绝（跳登录 / `409 ALREADY_INITIALIZED`），该 server 用户数仍为 1 |
| AC-6 错误密码不泄露 | Given 已初始化；When 分别用「存在用户名 + 错密码」「不存在用户名 + 任意密码」登录 | Then 均失败、不颁发 token、停留登录页，且**统一返回 `401 BAD_CREDENTIALS` 同文案**；对不存在账号也执行一次 scrypt 抹平时序 |
| AC-7 双包跨域登录 + 开箱即用 | Given client `:8080` 与 server `127.0.0.1:8081` 已起；When 首次在页面填 server 地址后走 setup → 登录 → 桌面 → 终端 | Then **全链路完成且期间 0 次编辑配置文件**（含无需手工编辑 CORS 白名单）；首次 `POST /setup/admin` 成功时自动把该请求 Origin 写入**该用户状态目录**的 `origins.json`（默认 `~/.local/state/cotfea/origins.json`）并锁定为唯一白名单项（裁决 21）；登录跨域 POST `/api/_core/v1/auth/login` 返回长期有效 Bearer token，token 不进 URL |
| AC-8 会话保持 | Given 已登录持 token；When 刷新 / 新标签访问 client / **server 服务重启** | Then 仍登录态、直进桌面壳；token 长期有效、无过期 / 无刷新，server 侧以 **SHA-256 指纹**（非明文）持久化到该用户的状态目录（默认 `~/.local/state/cotfea/`）；经 `Authorization` 头传递、不进 URL |
| AC-9 登出 | Given 已登录；When 点登出 | Then 回登录页，且旧 token 再调 `/api/*` 返回 401（登出即删 server 侧会话指纹） |
| AC-10 未登录拦截 | Given 无 / 失效 token；When 直调任意 `/api/*`（除初始化 / 登录 / 只读探测）或访问桌面路由 | Then 接口 401、前端守卫跳登录页、不返回业务数据。【待确认】静态资源是否服务端拦截；**AC-19 把本条扩展至 WS** |
| AC-11 凭证按 serverId 隔离（架构预留） | Given 连接层 / 凭证存储 / API 契约实现；When 静态审查或隔离检查 | Then 凭证以 `serverId` 为键存取、API 客户端按 `serverId` 键控、无硬编码地址 / 全局单例 token；本检查不依赖多 server UI |
| AC-12 多窗口同时打开与拖拽移动（变更 12 扩展） | Given 已登录桌面；When 点多个入口打开 ≥2 窗，并拖动某窗标题栏 | Then 各窗同时存在、实例注册表记录数 = 打开数、互不覆盖；拖拽期用 DOM `transform: translate3d()` + `rAF` 渲染、不逐帧写 Pinia，`mouseup` 后 `x/y` 一次性提交并生效，窗口位置随拖动实时可见 |
| AC-13 窗口三按钮 / 层级 / 焦点 / 任务栏恢复真实生效（变更 12 扩展） | Given 窗口 `normal`；When 依次点 最大化 / 最小化 / 关闭，并在多窗间点击切换、从任务栏点最小化项 | Then 最大化填满可用桌面区并可按 `prevRect` 还原；最小化以 `v-show` 隐藏并保留实例与 `prevState`，**任务栏 / Dock 列出该窗口且点击可恢复到原状态（不新建实例）**；点击任一窗口即置顶、成为 `activeId` 并更新递增 z-index，焦点态视觉可见；关闭即从注册表移除并 `unmount()`；四态 `normal / maximized / minimized / closed` 迁移正确；层级 / 焦点由框架层 WindowManager 统一维护、组件只读 `ctx.window` |
| ~~AC-14 伪终端回显且不触达宿主机~~ | — | **作废**（变更 3：终端改真实 shell）。由 AC-17 ~ AC-20 取代 |
| AC-15 占位图标 | Given 桌面；When 点 4 个占位图标 | Then 各弹「即将上线」、不开窗、无 `/api` 业务请求、无报错 |
| AC-16 服务可管理与仓库形态 | Given 两包已装 + 仓库落盘；When 用普通用户的 `cotfea-service start server` 这类命令分别管理 | Then 每个命令只作用于一个服务，省略服务名或同时写两个名字都会失败；status / start / stop / restart / enable / disable 对单个服务成功，`:8080` 与 `:8081` 随启停通断；**进程 uid 等于执行命令的用户且不是 root，server 仅监听 `127.0.0.1:8081`**；root 执行 start/stop/restart/status/enable/disable/run/env/daemon-reload 退出 78；`update <server|client>` 只更新那一个包，已最新不重装不重启，本地更新不降级，成功后只 restart 那一个服务且不 enable；root 跑完 `update` 的安装后不调用 `systemctl --user`；根仓清单与 `apps/{server,client,terminal}` 独立工程文件齐备 |
| AC-17 真实命令可执行 | Given 已登录且终端窗口连上 PTY；When 输入真实命令 | Then 返回该 shell 真实输出、退出码 / 提示符符合预期；`whoami` 等于用 `systemctl --user` 启动 server 的那个用户，且不是 root；shell 为**固定 bash**（该用户 `~/.config/cotfea/config.json` 的 `terminal.shell` 可改、UI 不露选择器）。判定命令集默认 `echo` / `whoami` / `pwd` / `date` 【待确认】 |
| AC-18 窗口关闭后 PTY 被回收 | Given 终端窗口已开且存在 PTY 子进程；When 点击关闭（含 WS 断连 / 页面刷新 / 网络中断） | Then **立即** `pty.kill()` + `process.kill(-pid, 'SIGKILL')` 杀整个会话进程组、server 侧会话同步销毁、**无孤儿进程**；**网络中断靠 WS ping/pong 探活判定断连后同样立即杀**（裁决 22：属连接存活检测，非空闲超时 / 兜底回收线程）；不设空闲超时、不设延迟宽限、不做兜底回收线程 |
| AC-19 未登录不能获得可用终端会话（裁决 20 修正） | Given 无 / 失效 token；When 发起终端 WS 并发送首帧认证 | Then **首帧认证失败即关闭 WS、不创建 PTY、无任何 shell 输出**；合法连接才 `spawn`。不用一次性 ticket、不设 `POST /api/terminal/v1/session` 端点；token 仅经**首帧认证消息**传递。与 AC-10 合并扩展至 WS |
| AC-20 token 不出现在 WS URL | Given 正常连接；When 抓包 / 审查 WS 请求 | Then **WS URL 与 query 中无任何凭据**（既无 Bearer token，也无 ticket）；token 仅经首帧认证消息传递（与 AC-7 / AC-8 / AC-19 口径一致） |
| ~~AC-21 命令审计日志存在~~ | — | **作废**（变更 8 第 4 条「目前不做这方面的考量」）：本期不做命令审计日志、不做命令白 / 黑名单、不设空闲超时 / 并发 PTY 上限 |

## 裁决映射说明

- **裁决 19**：场景侧 v3 曾把验收标准重编为 AC-1 ~ AC-16；本表沿用 AC-1 ~ AC-21，
  将其「开箱即用 0 改配置」并入 AC-7、「非 root / 回环」并入 AC-1 / AC-16、
  「长期会话跨重启」并入 AC-8、「纯 JSON 账号库」并入 AC-4。
- **裁决 20**：架构侧 v3 提出「未登录 WS 握手被拒（非 101）」与「token 仅经首帧」
  不自洽，并以一次性 ticket 求解。主理人否决 ticket，改为修正 **AC-19 措辞**：
  安全实质是「未登录者不创建 PTY、拿不到 shell」，由首帧认证失败即关闭满足；
  「非 101」这一实现层表述不再作为判定依据。
- **裁决 22**：AC-18 补入 WS ping/pong 探活，使「网络中断也杀 PTY」可达成，
  同时明确它不属于变更 8 第 4 条所排除的「空闲超时 / 兜底回收线程」。
- **裁决 24（变更 12）**：用户纠正「多窗口本就有拖拽 / 层级 / 焦点，且最小化 +
  层级必然要求任务栏恢复」。据裁决 19 不重编 AC 编号，把新能力并入 AC-12 / AC-13：
  AC-12 补拖拽移动，AC-13 补层级 / 焦点 / 任务栏恢复；「最小化后隐藏即终态」
  「本期无恢复入口」作废。窗口能力仍归框架层 WindowManager。

## 通过标准（汇总）

> **实现状态（用户 2026-11-27 确认，变更 12 修订）**：窗口与终端均为**本期实现项**。
> 窗口按变更 12 为**完整桌面窗口系统**（拖拽移动 / 层级 / 焦点 / 三按钮 /
> 任务栏恢复），AC-12 / AC-13 与终端 AC-17 ~ AC-20 必须以**可运行实现**通过，
> 不得以「占位」「契约骨架」「后续迭代」「仅文档」替代判定。
> 「最小化后隐藏即终态」「本期无恢复入口」等旧口径一律作废。

- 本期上线门槛：AC-1 ~ AC-13、AC-15 ~ AC-20 全部通过；AC-14、AC-21 不适用。
- 标 【待确认】 的口径在基线定稿时冻结后才能作为判定依据；在此之前该条
  只记录方向、不参与通过判定。
- 安全类（AC-3 / 4 / 6 / 9 / 10 / 19 / 20）任一失败即阻断发布。
- 基线 v3.1 已定稿（变更 9 / 11）：Node 运行时、来源校验、WS 鉴权相关判定细则
  按方案 A、裁决 20 / 21 / 22 / 23 落地；AC-14、AC-21 作废不影响门槛。
