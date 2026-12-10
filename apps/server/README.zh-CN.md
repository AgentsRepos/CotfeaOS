[English](README.md) · 简体中文

# @cotfea/server

CotfeaOS 的 API 服务。它**只提供 `/api/*`**，默认监听
**`127.0.0.1:8081`**，**不托管任何前端静态产物**。Vue3 客户端是另一个独立包
（`cotfea-client`，端口 8080），以跨域方式携带
`Authorization: Bearer <token>` 调用本服务。

> **安全警示**：登录 CotfeaOS 即获得该宿主机的真实 shell 命令执行能力。
> shell 以执行 `systemctl --user` 启动本服务的非 root Linux 用户运行，无沙箱、无账号映射、
> 无 sudo 包装。请保持服务仅监听回环、在反代层启用 TLS，并把 token 当作
> 长期凭据妥善保管。

## 技术栈

| 项 | 选型 |
|---|---|
| 运行时 | Node.js **>= 18**，由执行 `systemctl --user` 的用户提供（PATH、nvm、fnm、volta、asdf、nodenv、n 或 mise）；deb **不** `Depends: nodejs`、不 vendor、不锁 22、不硬编码 node 路径 |
| 框架 | Hono on Node + TypeScript（`hono`、`@hono/node-server` 1.x、`@hono/node-ws`）。上一选型：Fastify 4。不用 2.x 适配器，因其要求 Node ≥ 20 |
| 构建 | esbuild 打包为单个 `dist/server.mjs` |
| 账号库 | 纯 JS 原子 JSON 文件（不用 SQLite / `node:sqlite` / `better-sqlite3`） |
| 密码 | `node:crypto.scrypt`，随机 16B salt、N=16384/r=8/p=1，格式 `scrypt$salt$hash`，`timingSafeEqual` |
| token | `randomBytes(32)`，长期有效、无过期/无刷新；server 只存 **SHA-256 指纹** |
| 终端 | `node-pty` + `@hono/node-ws`（`ws`） |

## 常用命令

```sh
npm install
npm run typecheck     # tsc --noEmit
npm run build         # node build.mjs -> dist/server.mjs（另出 dist/index.mjs 别名）
npm test              # node --test test/store.test.mjs test/auth.test.mjs
node dist/server.mjs  # 前台运行；systemd 经 cotfea-service run server 调用
```

`dist/index.mjs` 是 `dist/server.mjs` 的字节级相同副本，仅为兼容把该 bundle
称作 `index.mjs` 的打包脚本（decisions.md §3）；两者是同一个单文件 bundle，
不是第二次构建。

本机（开发环境）无法启动外部进程，因此构建 / 测试**不在本机实跑**；CI 是
唯一的实际验证入口。

## 配置

`$XDG_CONFIG_HOME/cotfea/config.json`（默认 `~/.config/cotfea/config.json`），
在启动服务的那个用户第一次运行时创建。可用 `COTFEA_CONFIG` 覆盖路径。包内示例
（不含数据目录）在 `/usr/lib/cotfea-server/config.example.json`：

```json
{
  "host": "127.0.0.1",
  "port": 8081,
  "terminal": { "shell": "bash" }
}
```

`terminal.shell` 默认固定为 `bash`，仅可通过该配置文件修改，UI 不露出 shell
选择器。`host` 默认回环；对外暴露由使用者自行配置反向代理，默认绝不监听
`0.0.0.0`。文件里可以写 `dataDir`；不写就用下面的状态目录。

## 数据目录（`$XDG_STATE_HOME/cotfea`，默认 `~/.local/state/cotfea`）

| 文件 | 内容 |
|---|---|
| `accounts.json` | `{initialized, users[]}` —— 单个管理员，只有 scrypt 哈希 |
| `sessions.json` | token 的 **SHA-256 指纹** → 用户 id；无明文、无过期字段 |
| `origins.json` | 锁定的唯一 Origin 白名单项 |
| `init.lock` | `O_EXCL` 初始化并发锁（原子创建并释放） |

每次写入都走 `<file>.tmp.<pid>` → `fsync` → `renameSync` 原子替换，一次文件
替换即为整个「事务」。初始化额外以 `O_EXCL` 独占创建 `init.lock`，写前二次
校验 `initialized`，再原子替换并释放；并发的第二个请求返回
`409 ALREADY_INITIALIZED`。

## 首次使用顺序（重要）

Origin 白名单在**首次成功的** `POST /api/_core/v1/setup/admin` 时，取该请求
的 Origin 一次性登记并锁定（裁决 21）。因此必须：

1. 安装并启动两个服务；
2. **先在本机**打开客户端完成首次初始化（创建管理员）；
3. 之后才配置反向代理对外暴露。

若先配反代，最先到达 setup 的那个 Origin 会被锁定。全程无需手工编辑任何
CORS 白名单文件；Bearer token 始终是真正的鉴权边界。

## API 契约（base `/api/_core/v1`）

统一响应 `{ok:true,data}` / `{ok:false,error:{code,message}}`
（唯一例外是 `OPTIONS` 预检：`204`、无响应体）。

| API | 方法 | 鉴权 | 返回 |
|---|---|---|---|
| `/setup/status` | GET | 公开 | `{initialized,serverVersion,apiVersion,minClientVersion}` |
| `/setup/admin` | POST | 公开（首次） | `{user,token}` ＋登记 Origin |
| `/auth/login` | POST | 账号密码 | `{user,token}` |
| `/auth/logout` | POST | Bearer | 删除 token 指纹 |
| `/auth/me` | GET | Bearer | `{user}` |
| `/apps` | GET | Bearer | terminal active ＋ 4 个占位 |
| `/meta` | GET | 公开 | 版本与终端能力 |
| `/api/terminal/v1/ws` | GET (Upgrade) | 首帧认证 | 终端流 |

> **版本字段仅作信息返回（裁决 25）**：`serverVersion`、`apiVersion`、
> `minClientVersion` 只作架构预留返回，本期**不做服务端版本门禁**，不新增
> 版本请求头、无任何按版本拒绝的分支。理由：AC-1~21 无一条要求门禁；变更 8
> 第 2 条「先不增加复杂度」；`decisions.md` §6 把 `apiVersion` minor 兼容
> 跨度列为后续【待确认】；`delivery-plan.md` §7 风险表的「门禁」是风险应对
> 方向而非本期实现项。软件版本统一为 `0.2.3`，`v3.1` 是需求基线号，不是
> 软件版本。

状态码语义：`401` 无 / 失效 token（错误密码与账号不存在统一
`BAD_CREDENTIALS` 同文案）、`403` Origin 不在白名单、`409` 状态冲突
（`ALREADY_INITIALIZED` / `NOT_INITIALIZED`）、`400` 参数错误、
`422 WEAK_PASSWORD`（最短 8 字符）。

**未初始化窗口期**：只有 `/setup/status`、`/setup/admin`、`/meta` 可访问；
其余 `/api/*`（含 WS Upgrade）全部拒绝。该窗口期 `OPTIONS` 预检放行任意
Origin，初始化后受白名单约束。预检放行 `GET, POST, OPTIONS` 与头
`Authorization, Content-Type`；所有响应带 `Vary: Origin`。

## 终端 WebSocket 协议

端点 `/api/terminal/v1/ws`。**URL 与 query 中不含任何凭据** —— 没有 Bearer
token、没有 `?ticket=`、没有一次性 ticket，也**没有**
`/api/terminal/v1/session` 端点（裁决 20）。

帧为 JSON 字符串：

| 方向 | 帧 | 含义 |
|---|---|---|
| client → server | `{"type":"auth","token":"…","serverId":"…","cols":80,"rows":24}` | **必须是首帧** |
| server → client | `{"type":"ready","serverId":"…"}` | PTY 已创建（认证通过后）；回显 `serverId` 供 client 键控 |
| client → server | `{"type":"input","data":"…"}` | 键盘输入 |
| client → server | `{"type":"resize","cols":…,"rows":…}` | xterm 尺寸变化 |
| server → client | `{"type":"output","data":"…"}` | 真实 shell 输出 |
| server → client | `{"type":"error","message":"…"}` | 如 Node ABI 不受支持 |

首帧认证失败即立即关闭 WS：**不创建 PTY、不产生任何 shell 输出**。token 不
进日志。`serverId` 是 client 侧按 server 键控凭证的架构预留 —— 本期只连
1 台 server，服务端不按它分流，也不硬编码任何远端地址。

**关窗即杀**：WS `close` / `error` 立即执行 `pty.kill()` 与
`process.kill(-pid, 'SIGKILL')` 杀整个会话进程组；WS ping/pong 探活判定断连
（裁决 22，属连接存活检测）走同一条立即查杀路径。不设空闲超时、不设宽限、
不做兜底回收线程。

本期按裁决**不做**：命令白 / 黑名单、命令审计日志、空闲超时回收、并发
PTY 上限。

## node-pty ABI 布局

`node-pty` **不基于 N-API**，其原生模块与 `process.versions.modules` 绑定。
CI 按 Node 18/20/22/26 × amd64/arm64（ABI 108/115/127/147）预编译 `.node`，deb
安装到：

```
/usr/lib/cotfea-server/pty/<abi>-linux-<arch>/pty.node
```

运行时按 `process.versions.modules` 与机器架构选目录：deb / CI 用 Debian
架构名 `amd64` / `arm64`，而 Node 的 `process.arch` 报告 `x64` / `arm64`；
加载器先探测 Debian 名、再探测 Node 原值，两种布局都能工作。覆盖外的 Node
版本在终端给出明确报错，**不在目标机编译**。

已知运行时前提：Debian 12 官方源 Node 18.19.0 满足 `>= 18`；Ubuntu 22.04
官方源仅 12.22.9 **不满足**，需 NodeSource 或改用 Ubuntu 24.04。这属外部
运行时前提依赖，不计入「0 改配置」。

## 许可

MIT。
