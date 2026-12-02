# @cotfea/client

[English](README.md) · 简体中文

CotfeaOS 的 Web 桌面壳。本工程是**纯静态 Vue 3 SPA + 一个极轻的 Node 静态服务**，
不含任何业务逻辑，也不存账号：账号、会话、终端 PTY 全部在 `@cotfea/server`
（`cotfea-server.deb`，仅出 `/api/*`，默认仅监听 `127.0.0.1:8081`）。浏览器从
`:8080` 取页面，**跨域**调用 server API。

## 本工程内容

| 关注点 | 位置 |
| --- | --- |
| Setup / Login / Desktop 视图 | `src/views/` |
| 框架层 WindowManager | `src/window-manager/`、`src/stores/window.ts` |
| 按 `serverId` 键控的连接、凭证、`fetchApi` | `src/connection/` |
| 组件 manifest 注册表 | `src/apps-registry.ts` |
| 轻静态服务（`:8080`、CSP、SPA fallback） | `serve.mjs` |

## 开箱即用（0 手工改配置）

装好两个包并启动服务后，唯一的手工输入是**首次在页面填写 server 地址**。
不编辑配置文件、不编辑 CORS 白名单、不配反代：

1. 打开 `http://<host>:8080/`，填写 server 基地址（如 `http://127.0.0.1:8081`），
   按 `serverId` 键控保存在浏览器本地。
2. 页面探测 `GET /api/_core/v1/setup/status`；未初始化则导向 `/setup`，在**该**
   server 上创建管理员。
3. 用该账号登录，返回长期有效的 Bearer token，按 `serverId` 保存；经
   `Authorization` 头传递，**不进 URL**。
4. 进入桌面。刷新不掉线（token 无过期、无刷新）。登出清该 `serverId` 凭证并
   跳登录页。

请**先在本机完成首次 setup，再配置反向代理对外**：首次 `POST /setup/admin`
会把该请求的 Origin 登记为 server 唯一的白名单项。

## 完整桌面窗口系统

所有窗口状态由框架层独占的 Pinia 注册表（`src/stores/window.ts`）持有。组件只拿到
只读的 `ctx.window`，**不得自管层级 / 焦点 / 位置 / z-index**。

- **多开**：注册表按 `windowId` 持有实例；重复点终端图标新建实例（AC-12）。
- **拖拽移动**：标题栏 `pointerdown` 起拖；拖拽期只改 DOM
  `transform: translate3d(...)` 并用 `requestAnimationFrame` 节流，**不逐帧写
  Pinia**；`pointerup` 一次性提交 `x/y`。
- **层级 / 焦点**：WindowManager 维护 `activeId` 与单调递增 `nextZ`；点击任一
  窗口（含从任务栏恢复）即置顶、设为活动窗口，活动态的标题栏 / 边框 / 阴影
  视觉可见。
- **三按钮**：最大化填满桌面舞台区并快照 `prevRect`，还原按快照恢复；最小化用
  `v-show` 隐藏但**保留组件实例**（xterm.js 实例与 WS 不断开）并快照
  `prevState`；只有 `close` 才从注册表移除并 `unmount()`。
- **任务栏 / Dock 恢复**：底栏列出所有非 `closed` 窗口；点击最小化项恢复到
  `prevState` / `prevRect` 并置顶，**不新建实例**；点击已聚焦窗口可再次最小化。
- 四态状态机：`normal ↔ maximized`、`normal|maximized → minimized`、
  `any → closed`（`src/window-manager/state-machine.ts`）。注册表**仅内存、
  不落盘**；窗口布局持久化（跨刷新保留位置 / 尺寸 / 层级）属后续增强，本期不做。

## 连接层与凭证

`src/connection/registry.ts` 在 `localStorage` 里按 `serverId` 保存连接映射
（`serverId` 由规范化后的 server 基地址派生，规范化会拒绝 `://` 之外的路径、
query、fragment 与非法协议）。本期只有一个活动 `serverId` 指针 —— **不做**
server 列表 / 切换 UI、**不做 SSO** —— 但**无硬编码地址、无全局单例 token**：
每次请求都经 `getToken(serverId)` 取回。`src/connection/api.ts` 拼
`base /api/_core/v1 + path`、附 `Authorization: Bearer <token>`；`401` 清该
`serverId` 凭证并跳登录页，`403` / `409` 抛带明确文案的类型化错误。

## 组件接入契约

`apps/terminal` 是首个真实组件。`src/apps-registry.ts` 静态注册其 `manifest.json`
（Vite 构建期内联该 JSON），运行时通过 `import(entry)` 加载组件包。组件导出
`mount(el, ctx)` / `unmount()`；`ctx.window` 提供
`{ id, state, maximize, restore, minimize, close, onStateChange }`，另有
`ctx.fetchApi()`（绑定活动 `serverId`、自动附 Bearer）与 `ctx.serverId`。部署时把
组件产物放到 `<静态根>/apps/terminal/index.js`，`manifest.json` 同目录，路径与
manifest 的 `entry` 字段一致。

## 脚本

| 命令 | 作用 |
| --- | --- |
| `pnpm build` | `vite build` → `dist/`（静态 SPA） |
| `pnpm typecheck` | `vue-tsc --noEmit` |
| `pnpm dev` | Vite 开发服务器（同样不代理 `/api/*`，按设计跨域直连） |

## 轻静态服务与 CSP

`serve.mjs` 只用 Node 内置 `http`。它托管静态根（默认
`/usr/share/cotfea-client`，可用 `COTFEA_CLIENT_ROOT` 覆盖），提供正确 MIME、
SPA fallback、路径穿越防护与 `:8080` 上的安全响应头（端口 / 绑定地址可用
`COTFEA_CLIENT_PORT` / `COTFEA_CLIENT_HOST` 覆盖）。**不含业务逻辑、不代理
`/api/*`**：这类请求本地直接返回 `404`，浏览器直连 server。

`Content-Security-Policy` 用 `script-src 'self'`（无内联脚本、无 eval）缓解 XSS。
由于 server 地址是用户在运行时填写，`connect-src` 默认放行
`http: https: ws: wss:`，保证任意地址都 0 改配置可用；生产可设
`COTFEA_SERVER_ORIGINS`（逗号分隔的 origin 列表）收紧到已知 server。

## 安全须知

- Bearer token 是**长期凭据**：无过期、无刷新，直至登出或删账号才失效。请按
  密码对待，并在反代层启用 TLS。
- 登录 CotfeaOS 即获得 server 宿主机上的真实 shell，身份为用 `systemctl --user`
  启动 server 的那个非 root 用户。详见 `apps/terminal/README.md`。

## 验证

本仓所在机器无法启动外部进程，构建由 Linux CI 实跑验证。11 步手工验证（setup、
登录、多窗口拖拽 / 焦点 / 三按钮 / Dock 恢复、终端 `whoami`、登出）见
`docs/product/delivery-plan.md` §6。
