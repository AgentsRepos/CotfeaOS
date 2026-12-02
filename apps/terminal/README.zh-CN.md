# @cotfea/terminal

[English](README.md) · 简体中文

CotfeaOS 的**首个真实组件**，也是组件接入契约**双侧参考实现**的 client 侧：
用 xterm.js 渲染窗口，经 WebSocket 连接真实 shell。server 侧 PTY/WS 端点在
`@cotfea/server`，本工程只包含浏览器侧。

> 安全须知：登录 CotfeaOS 即获得 **server 宿主机上的真实 shell**，运行身份为
> 用 `systemctl --user` 启动 server 的那个非 root 用户。应用内管理员账号只用于登录鉴权，不映射为
> Linux 系统账号；没有沙箱、没有 sudo 包装、没有账号映射。

## Manifest（`manifest.json`）

| 字段 | 值 / 含义 |
| --- | --- |
| `id` | `terminal` |
| `name` | `{ en, zh-CN }` 双语名称 |
| `version` / `icon` | 组件版本 / client 用于渲染的图标标识 |
| `entry` | `/apps/terminal/index.js`，运行时 ESM 包 URL |
| `route` | `/apps/terminal`（仅元信息，本期无 router） |
| `apiNamespace` | `terminal` |
| `backend` | `/api/terminal/v1`；WS 端点为 `${backend}/ws` |
| `permissions` | `["terminal:rw"]` |
| `status` / `kind` | `active` / `window` |
| `window` | `defaultWidth`、`defaultHeight`、`defaultX`、`defaultY`、`maximizable`、`minimizable`、`singleton:false`（可多开） |

client 在构建期注册该 manifest（`apps/client/src/apps-registry.ts`），运行时用
`import()` 加载 `entry`。部署时把 `dist/index.js` 与 `manifest.json` 放到
`<静态根>/apps/terminal/`。

## 组件接入契约

```ts
mount(el: HTMLElement, ctx: ComponentContext): void
unmount(windowId?: string): void   // 省略 windowId 则卸载全部实例
```

每个窗口按 `ctx.window.id` 持有独立的 Vue app，重复点击终端图标会得到互不干扰
的新实例（AC-12）。`ctx` 提供：

- `ctx.window` —— **只读** `{ id, state, maximize, restore, minimize, close,
  onStateChange }`。组件只用 `state` 与 `onStateChange` 在最大化 / 任务栏恢复后
  重新 fit；**不自管层级 / 焦点 / 位置 / z-index**（这些归 client 的
  WindowManager）。
- `ctx.serverId` —— 当前选中 server 的键。
- `ctx.serverBaseUrl` —— 规范化后的 server origin，用于构造 WS URL。
- `ctx.getToken()` —— 该 `serverId` 的长期有效 Bearer token，**仅**用于 WS
  首帧认证消息。
- `ctx.fetchApi()` —— 绑定 `serverId`、自动附 Bearer 头（终端走 WS，不使用）。

`serverBaseUrl` / `getToken()` 是对最小 `ctx` 的两个只读补充：构造无凭据的 WS
URL、以及用首帧消息认证都必须用到它们；二者都不允许组件设置窗口状态。

## WebSocket 协议

端点 `/api/terminal/v1/ws` —— **URL 与 query 中没有任何凭据**（既无 Bearer
token，也无一次性凭据，也不设 `/session` 端点）。浏览器 WebSocket 不能自定义
头，因此鉴权用**首帧 JSON 消息**：

```
client -> server  （建连后第一帧，必须最先发）
  {"type":"auth","token":"<Bearer token>","serverId":"...","cols":80,"rows":24}

server -> client
  {"type":"ready","serverId":"..."}       token 有效，PTY 已 spawn（serverId 仅回显，client 忽略）
  {"type":"output","data":"<PTY 输出>"}
  {"type":"error","message":"..."}         PTY 不可用等服务端错误（随后关闭）

token 无效时**不发任何帧**：server 直接关闭 WS、不创建 PTY、无 shell 输出
（AC-19）。`auth-error` / `exit` 帧作为与其它实现兼容的可选形式保留。

client -> server  （认证之后）
  {"type":"input","data":"<按键字节>"}
  {"type":"resize","cols":N,"rows":M}
```

server 在 spawn shell **之前**校验 auth 帧；校验失败即关闭 WS、不创建 PTY、无
shell 输出（AC-19）。连接存活检测用 WS 协议层 ping/pong（浏览器自动回 pong）；
client 侧不重连、不设空闲超时、不做兜底回收线程。

## 生命周期

- **关窗即杀 PTY**：`unmount()` → `dispose()` → `conn.close()`。server 在 WS
  close / error 时立即杀整个 PTY **进程组**，无孤儿进程；页面刷新、网络中断
  同样触发。
- **最小化不杀任何东西**：client 用 `v-show` 保留本组件实例，xterm.js 实例与
  WS 连接都不断；任务栏 / Dock 可把窗口恢复到原状态。只有 `closed` 才触发
  `unmount()`。
- **切 server / 登出**：client 关闭所有窗口，即关闭所有 WS；会话不跨 server
  复用。

## 构建

```sh
pnpm install
pnpm build       # vite build（lib 模式）-> dist/index.js，单个自包含 ESM
pnpm typecheck   # vue-tsc --noEmit
```

产物自带 Vue、xterm.js、FitAddon（无 external），xterm 样式在运行时注入，因此
不需要 importmap、不需要额外 CSS 文件，也满足 CSP `script-src 'self'`。

## 本期明确不做

命令白 / 黑名单、命令审计日志、空闲超时回收、并发 PTY 上限、shell 切换 UI。
shell 固定 `bash`（可在启动用户的 `~/.config/cotfea/config.json` 改，UI 不露出选择器）。
窗口布局持久化（跨刷新保留位置 / 尺寸 / 层级）同属后续增强。
