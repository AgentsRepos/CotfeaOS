# 决策与权衡

> 主理人裁决记录。需求变更导致的作废结论、被否决的备选方案及理由集中在此，
> 供最终《项目交付方案》引用。成员产出相互矛盾时以主理人裁决为准。
> 2026-11-27 变更 8 新增 7 条动手前决策；**变更 9 已按方案 A 全部定稿、
> 解除实现暂停，基线 v3.1 已定稿**；**变更 12 纠正窗口系统范围（裁决 24）**。
> 本文件中残留的「待拍板 / 仍暂停」字样均为当时状态的历史记录；当前基线以
> 变更 9 / 12 与 §2.1 为准，**流水线状态以「用户『稍微停一下』后 Phase 3 暂停」
> 为准**（零实现文件落盘，不自动恢复实现）。

## 1. 三轮需求变更的作废清单（已裁决）

| 轮次 | 触发 | 作废的既有结论 |
|---|---|---|
| 变更 1 | 终端组件 + 多窗口 | 「最小桌面壳 = 顶栏 + 壁纸 + 4 占位图标」；本期范围从「登录 + 占位壳」升级为「登录 + 窗口系统 + 一个真实组件」 |
| 变更 2 | 两个安装包 + 多 server | 单 deb；server 同源托管 Vue 静态资源；`/usr/lib/cotfea/web`；Cookie `cotfea_sid` HttpOnly + SameSite=Strict + **不开 CORS**；「否决 JWT / localStorage token」的旧理由；「静态资源不拦截」；`apps/{server,desktop}` 二工程目录树；`cotfea@.service` 因单实例数据锁暂不启用（澄清：多 server 指多台主机，非同机多实例） |
| 变更 3 | 终端改真实 shell | 前端伪终端；预设命令回显；「不接后端 PTY / 不执行宿主机命令」；「终端无后端接口、不引入 WebSocket / PTY」；Out of Scope 里的「真实 shell / WS+PTY」；v2 AC-14 及所有「不触达宿主机」验收口径 |
| 变更 8 | 动手前 7 条决策 | 「CORS 白名单默认拒绝任意来源、需显式配置 client 地址」；「Bearer token 有效期 / 刷新待定」；「PTY 空闲超时回收 + 兜底策略」；「命令审计日志 / 并发 PTY 上限」；「server 监听 `0.0.0.0:8081`」；「两包各 vendor 一份 Node 22」；「systemd `User=` 开放 root 选项」；AC-21 |
| 变更 12 | 窗口系统范围纠正（用户指出多窗口本就有拖拽 / 层级 / 焦点，最小化 + 层级必然要求任务栏恢复） | 「基础多窗口 = 多开 + 三按钮，不做拖拽 / 层级 / 焦点 / 任务栏恢复」；「最小化后隐藏即终态」；「本期无恢复入口」；S14 中「拖拽窗口 / 任务栏恢复」属 Won't；roadmap「本期不做的窗口能力」；产品 README 待确认 #9。仅保留「窗口布局持久化」为后续增强，详见裁决 24 |

## 1.1 架构侧 v2 复用 / 作废登记

> 梁承宇《架构方案 v2》回传于链式需求变更前，按旧范围（单 deb / 同源托管 /
> Cookie / 终端路径 A 纯前端）产出，**整体不作定稿**。以下逐条标注，
> 供 v3 重做时取用，避免团队误用旧稿。

| 项 | 处置 | 说明 |
|---|---|---|
| 单 deb + server 同源托管 Vue 静态资源 + `/usr/lib/cotfea/web` | **作废** | 变更 2 已拆两个 deb，server 只出 `/api/*` |
| Cookie `cotfea_sid` HttpOnly + SameSite=Strict + 不开 CORS | **作废** | 变更 2 改 Bearer token + CORS 白名单 |
| 纯 JS 原子 JSON 存储（否决 better-sqlite3 / node:sqlite / sql.js） | **复用（变更 9 定稿）** | 原理由是「deb 零原生依赖」；变更 3 的 `node-pty` 已必然引入原生编译，故曾改判 SQLite。**变更 8 第 5 条**质疑 Node 定位后，`node:sqlite`（需 Node ≥ 22.5）与系统 Node 18/12 不兼容；**变更 9 采纳方案 A**，纯 JSON 原子存储（`writeFile` + `rename` + `init.lock` O_EXCL）正式定为账号库，见 §2.1 |
| 终端「路径 A 纯前端窗口」为默认、路径 B 待确认 | **作废** | 变更 3 已定真实 shell |
| `apps/desktop` 命名 | **作废** | 变更 2 改为 `apps/client` |
| 顶栏任务栏 / Dock 最小化恢复 | **复用（变更 12 起纳入本期）** | 原判「超出用户选的基础多窗口」已由**变更 12** 推翻：有最小化 + 层级就必须有恢复入口，否则窗口永久丢失、逻辑不自洽。AC-13 改为「最小化 `v-show` 保留实例、任务栏可恢复」，见裁决 24 |
| 框架层自研 WindowManager（状态归框架层、组件只读 `ctx.window`）、窗口四态状态机 `normal/maximized/minimized/closed`、manifest v1 字段（含 `window`/`kind`/`singleton`）、构建期扫描生成 registry | **复用** | 与 v3 不冲突；终端仍作双侧参考实现，但需补 server 侧 PTY/WS 端点注册 |
| `scrypt` + 随机 salt + `timingSafeEqual`、`init.lock` O_EXCL 独占锁 + 写前二次校验、`users` 存数组为多用户铺路、同 IP/用户名 5 次失败锁 60s | **复用** | 与 v3 不冲突；变更 8 若采纳纯 JSON 账号库，`init.lock` O_EXCL + 原子 rename 正是其并发基础 |
| `dpkg-deb --build` + `scripts/build.mjs`、helper 七子命令（run/start/stop/restart/status/daemon-reload/env）、systemd 加固（`NoNewPrivileges` / `ProtectSystem=strict` / `PrivateTmp`） | **复用** | 拆成两包后各带一份 unit，helper 归 server 包 |
| 路径 B 的 WS 安全分析骨架：复用会话鉴权、Origin 校验防 CSWSH、未初始化/未登录拦截升级、审计写 journald、PTY 并发/空闲上限、`unmount()` 时关 WS 并终止 PTY | **复用（改写鉴权 + 删增强项）** | 改为 Bearer token + 首帧认证消息；Cookie 相关表述作废；**变更 8 第 4 条**：命令审计、空闲超时、并发上限本期不做，仅保留关 WS 即终止 PTY（第 3 条「关窗就杀」） |
| 契约冻结点清单（`/api/_core` 与 `/api/<id>` 命名空间、权限集中 server、单管理员单角色） | **复用** | 需补 `client vX ↔ server vY` 版本兼容矩阵与最低兼容版本 |
| 验证章节「输入 help/echo/date/about 得预设回显」 | **作废** | 由 AC-17 ~ AC-21 取代（见 [acceptance.md](acceptance.md)）；其中 AC-21 再由变更 8 第 4 条作废 |

## 2. 主理人裁决（用户已确认）

| # | 争议点 | 裁决 |
|---|---|---|
| 1 | 服务与桌面是否两个工程 | **是**。`apps/` 下各自独立工程（独立 package.json + 双 README + 源码），同一 git 仓 |
| 2 | 两个安装包 | **是**。`cotfea-server.deb` 与 `cotfea-client.deb`，server 只出 `/api/*`、client 自带轻静态服务 |
| 3 | 多 server 认证 | **每 server 各自独立登录**（独立账号库 / 初始化 / 会话，不做 SSO）；client 按 serverId 隔离凭证；本期仅架构预留 |
| 4 | 跨域鉴权 | **Bearer token + 来源校验**。放弃 HttpOnly Cookie；token 不进 URL，XSS 用 CSP 缓解。**变更 8 第 7 条**把「白名单默认拒绝、需显式配置」改为**开箱即用**（0 手工改配置），机制实现期由架构侧定 |
| 5 | 终端运行身份 | **service 以哪个 Linux 系统用户执行，shell 就是哪个用户身份**。不做账号映射 / 切换 / sudo 包装 / 沙箱；应用内管理员账号与 Linux 系统账号解耦 |
| 6 | shell 选择 | **固定 bash + 配置文件可改**，本期 UI 不露出选择器 |
| 7 | 窗口状态归属 | **框架层 WindowManager**，Pinia 为内部状态载体；组件只读 `ctx.window`，不得自管层级 / 焦点 |
| 8 | 流水线节奏 | 需求稳定前暂停；变更 4~8 仅解除「产品文档」部分；**变更 9（用户「可以，动手吧」）已解除全部暂停**，Phase 1→4 重跑 |
| 9 | 窗口与终端的实现状态 | **本期必须落地的实现项**，非占位、非后续迭代、非仅契约骨架。窗口交付可运行 WindowManager（实例注册表 + 四态状态机 + 三按钮真实生效）；终端交付 client xterm.js 窗口 + server PTY/WS 真实 shell。AC-12/13、AC-17~20 为对应实现项验收，不得以占位替代通过 |
| 10 | 文档语言约定（三层分离） | **产品文档** `docs/product/` 统一中文、不做双语切换、`README.md` 为唯一中文主索引；**项目根文档** `README.md` 英文默认 + `README.zh-CN.md` 中文 + 顶部 `English · 简体中文` 切换（参照 mingle-cli）；**组件工程文档** `apps/*/` 沿用双语。否决「产品文档也做全量双语 / 产品文档目录放切换链接」：与用户明确约定冲突，且平白增加同步维护成本 |
| 11 | systemd 运行账号（变更 8-1） | **已被裁决 30 取代**。原定稿是非 root 专用系统账号 `cotfea`。用户纠正「非 root 就可以」的意思是 systemd 用户服务，不是固定账号 |
| 12 | Bearer token 生命周期（变更 8-2） | **长期有效、不增加复杂度**：无过期时间、无刷新、无自动失效；仅登出（删会话）或删除账号时失效；server 持久化 token 到数据目录，**服务重启后仍有效**；不做 token 轮换 / 黑名单 / JWT 声明。原「有效期 / 刷新 / 注销失效」待确认项关闭 |
| 13 | PTY 生命周期（变更 8-3） | **关窗就杀**：窗口 close / WS 断连 / 刷新 / 网络中断 → 立即 `kill` PTY **进程组**（含子进程）确保无孤儿；**不设空闲超时、不设延迟宽限、不做兜底回收线程**。原「回收超时阈值与兜底策略」待确认项关闭 |
| 14 | 终端安全增强策略（变更 8-4） | **本期不做**（用户「目前不做这方面的考量」）：命令白 / 黑名单、命令审计日志、空闲超时回收、并发 PTY 上限**全部不做**。仅保留必要鉴权边界：未登录 WS 握手拒绝、首帧 token 认证、Origin 校验、token 不进 URL、关窗即杀。**AC-21 作废**；§4 连带代价第 5 条、§5 风险应对列同步改写 |
| 15 | server 监听地址（变更 8-6） | **默认仅监听 `127.0.0.1:8081`**，不直接暴露局域网；对外访问由使用者**自行配置反向代理**；绑定地址可配。原 `0.0.0.0:8081` 方案作废 |
| 16 | 开箱即用（变更 8-7） | 装完两包、起服务后，**除首次在页面填 server 地址外 0 条手工改配置**即可走通全流程；CORS 不得要求用户手工编辑白名单文件。与 `requirements.md` §1 成功标准一致。**Bearer token 始终是真正鉴权边界**，server 回环监听 + 反代层是网络边界。具体机制（默认放行同主机 client origin / client 同源反代 `/api/*` / 首次 setup 登记 origin）由架构侧实现期选型 |
| 17 | Node 运行时与账号库（变更 9） | **方案 A 定稿，安装依赖由裁决 31 收窄**：Node 作外部环境、不 vendor、不锁 22；deb **不再** `Depends: nodejs`。账号库 = 纯 JS 原子 JSON（`writeFile` + `rename` + `init.lock` O_EXCL），不用 SQLite / `node:sqlite`；`node-pty` 的 `.node` 由 CI 按目标 Node 大版本 × 双架构编译。B / C 作废，见 §2.1 |
| 18 | 开箱即用机制归属（变更 9） | **交架构侧实现期选型**，硬约束不变（0 手工改配置、不要求手工编辑 CORS 白名单）；Bearer token 是真正鉴权边界。**已知限制如实标注**：Ubuntu 22.04 官方源 Node 12.22.9 不满足 `>= 18`，需 NodeSource 或改用 Ubuntu 24.04，属运行时前提依赖、不计入「0 改配置」 |
| 19 | AC 编号体系（场景侧 v3 回传后裁决） | **不重编**：继续沿用 `acceptance.md` 的 AC-1 ~ AC-21（AC-14 / AC-21 作废）。场景侧 v3 曾把验收标准重新连续编号为 AC-1 ~ AC-16，但 `requirements.md` / `decisions.md` / `acceptance.md` / `user-stories.md` / `changelog.md` / 根文档等 6 处以上引用了 AC-10 / 12 / 13 / 16 / 17~20 / 21，重编号会造成全仓引用断裂、返工成本高。裁决：场景侧 v3 的**实质判定内容**映射到现有编号并补充空缺（新增开箱即用、非 root / 回环、长期会话跨重启等判定），编号不变 |
| 20 | WS 鉴权阶段与一次性 ticket（架构侧 v3 回传后裁决） | **坚持基线：首帧认证消息，不引入一次性 ticket**。架构侧提「`POST /session` → ticket → WS `?ticket=` Upgrade 校验」并否决首帧带 token，理由是「未登录也能拿 101、与『非 101』冲突」。裁决：① 一次性 ticket 已在 §3 明确否决（增加服务端状态 / TTL / 单次消费 / 吊销复杂度，与用户「不增加复杂度」基调冲突）；② ticket 进 query 仍会被反代 / 日志记录，违背「凭据不进 URL」精神；③ **修正 AC-19 措辞**：由「未登录 WS 握手被拒（非 101）」改为「未登录者无法获得可用终端会话 —— 首帧认证失败即关闭 WS、不创建 PTY、无 shell 输出」。安全实质（不创建 PTY）不变且逻辑自洽。故架构侧 §1 流程图 / §4 API 表 / §6 中的 `ticket` 与 `/api/terminal/v1/session` 一律删除，WS 端点为 `/api/terminal/v1/ws`（无 query 凭据） |
| 21 | 开箱即用来源校验机制与 setup 抢跑风险（架构侧 v3 回传后裁决） | **采纳架构侧选型 (c)**：首次 `POST /setup/admin` 成功时把该请求 Origin 写入**该用户状态目录**的 `origins.json`（默认 `~/.local/state/cotfea/origins.json`；裁决 30 之前写的是 `/var/lib/cotfea/origins.json`）并锁定为唯一白名单项，0 手工改配置、反代自定义域名自动覆盖。否决 (a) / (b) 的理由采信。**抢跑风险用既有约束收敛、不新增机制**：server 默认仅 `127.0.0.1` + 使用者自行反代 ⇒ 使用者应**先在本机完成首次 setup，再配置反代对外**；README / install.sh 必须显式写出这条顺序要求。架构侧提的「登记后再由管理员二次确认」列后续增强，本期不做（不增加复杂度）。未初始化窗口期仅 `/setup/status`、`/setup/admin`、`/meta` 三个只读 / setup 相关端点放行任意 Origin，其余 `/api/*` 全拒 |
| 22 | 断网时 PTY 回收（架构侧 v3 指出的可达性缺口） | **采用 WS ping/pong 探活**：server 定期发 ping，超时未收到 pong 即判定断连并立即 kill PTY 进程组。明确 ping/pong 是**连接存活检测**，不是「空闲超时回收」，也不是「兜底回收线程」，不违反变更 8 第 3 / 4 条；它是实现「网络中断也杀 PTY」（AC-18 / `requirements.md` §7）的必要机制。TCP keepalive 作为补充，不额外加定时扫描 |
| 23 | node-pty ABI 结论、token 存储细化、未初始化公开端点 | ① **采信架构侧核实结论：node-pty 不基于 N-API**（仍用 NAN、README 要求本地编译、社区以 `node-gyp rebuild` 解决不兼容），不能假定跨 Node 大版本 ABI 稳定；采纳 `Node 18/20/22 × amd64/arm64` 6 份 `.node`、按 `process.versions.modules` 选 `<abi>-linux-<arch>/pty.node` 加载、**每 arch 仍 1 个 .deb**（内含 3 个 ABI 变体），release 保持 4 个 artifact；覆盖外 Node 版本终端明确报错、不在目标机编译。② **采纳 token 存 SHA-256 指纹而非明文**（校验比对指纹），仍属「长期 token 持久化」细化。③ 未初始化期公开白名单：`/setup/status`、`/setup/admin`、`/meta`（只读 / setup 相关，不含业务数据），其余 `/api/*` 全拒 —— 微调 `requirements.md` §1 / §5 措辞 |
| 24 | 窗口系统范围纠正（用户「多窗口 是有 拖拽移动 层级 焦点的啊，有最小化 和 层级 所以 任务栏 恢复 应该也是有的」） | **旧「基础多窗口 = 多开 + 三按钮，不做拖拽 / 层级 / 焦点 / 任务栏恢复」整体作废**。理由：既有最小化又有层级，却没有恢复入口 ⇒ 窗口最小化后永久丢失，逻辑不自洽；用户明确多窗口本就含拖拽、层级、焦点。① 本期升级为**完整桌面窗口系统**：拖拽移动、层级 / 焦点、任务栏 / 最小化恢复与三按钮、四态状态机一并实现；② 据裁决 19 **不重编 AC 编号**，把新能力并入 AC-12（拖拽）与 AC-13（层级 / 焦点 / 任务栏恢复）；③「最小化后隐藏即终态」「本期无恢复入口」「S14 拖拽 / 任务栏恢复属 Won't」「roadmap 本期不做的窗口能力」全部作废，只保留**窗口布局持久化**为后续增强；④ **保留**「状态归框架层 WindowManager、组件只读 `ctx.window`、不得自管层级 / 焦点」——这是对状态主权的约束，不是对能力本身的裁剪；⑤ Vue3 适配：拖拽期 DOM `transform: translate3d()` + `rAF` 节流、`mouseup` 提交 `x/y`，最小化 `v-show` 保留实例、仅 `closed` 触发 `unmount()`；⑥ 变更 12 当时**仅同步文档**，其后用户「继续」已由**变更 13** 解除暂停并恢复 Phase 3 |
| 25 | 版本门禁（impl-packaging 提议 `X-Cotfea-Client-Version` + server 拒绝；impl-client 反对） | **本期不做版本门禁**。`/meta` / `/setup/status` 继续返回 `apiVersion` / `minClientVersion` 作架构预留（AC-1 要求），但 client 不加请求头、不加前端版本提示、server 不加 426 / 409 拒绝、CI 不加冒烟断言。否决理由：AC-1~21 无一条覆盖版本门禁；变更 8-2「先不增加复杂度」；本文件 §6 把 `apiVersion` 兼容跨度列为【待确认，架构侧定】后续开放项；`delivery-plan.md` §7 的「门禁」仅为**风险应对方向**而非本期实现项。三个 worker 直连形成的「本期不做」共识与本裁决一致，予以确认；但**跨 worker 结论须经主理人中转**，不得绕过独立核验（本次直连即漏掉裁决 26 / 27 两处缺陷） |
| 26 | 软件版本号体系（`3.1.0` vs `0.1.0` 冲突） | **全仓软件版本统一 `0.1.0`**。`3.1` 是**需求基线文档版本号**，不是产品软件版本；`apps/server/src/config.ts` 的 `SERVER_VERSION` / `MIN_CLIENT_VERSION`、`apps/server/package.json`、`apps/server/test/auth.test.mjs` 断言里的 `3.1.0` 全部改为 `0.1.0`；`API_VERSION='v1'` **保持不变**（API 契约版本与软件版本是两套体系）。根 `package.json` / client / terminal / manifest 均为 `0.1.0`，`scripts/build.mjs` 从根 `package.json` 读版本注入 control。理由：`MIN_CLIENT_VERSION='3.1.0'` 若未来启用门禁会把 `0.1.0` client 全部误判为过旧而拒绝，属埋雷，本期先清掉 |
| 27 | client systemd unit 的 `ExecStart`（`/usr/bin/node` vs `ExecStart=node`） | **已被变更 20 改写为 `ExecStart=/usr/lib/cotfea-client/cotfea-service run client`**。当时定稿是 `/usr/bin/env node`，因为 systemd 要求首个 token 为绝对路径，又不能硬编码 Node 路径。用户服务的默认 PATH 不含 nvm/fnm，所以由绝对路径的 `cotfea-service` 在启动用户的环境里解析 Node。server unit 是 `ExecStart=/usr/bin/cotfea-service run server` |
| 28 | 骨架期 `pnpm-lock.yaml` 缺失（Phase 4 复审发现，CI 首步必挂） | **三处安装入口改条件式**：有锁文件 → `pnpm install --frozen-lockfile`；无锁文件 → `pnpm install --no-frozen-lockfile` 生成并提示提交回仓库。① 事实：全仓无 `pnpm-lock.yaml`（`.gitignore` 未忽略、非误删），但 `ci.yml` 第 1 个实际步骤、`release.yml` → `build.mjs`、`Taskfile.yml install` 全部写死 `--frozen-lockfile`，`build.mjs` 自己仅留「将失败」警告未处理；pnpm 在 CI 下默认冻结，缺锁文件必报 `ERR_PNPM_NO_LOCKFILE`，**根本到不了冒烟步骤**。② **不手写 / 不伪造锁文件**：本机无法启动外部进程且 pnpm 未安装，伪造 `pnpm-lock.yaml` 会破坏依赖树与 integrity 校验、比缺失更危险。③ **不放弃冻结语义**：维护者首次 Linux / CI 构建生成并提交锁文件后，三处自动回到可复现的 `--frozen-lockfile`，无需再改代码。④ 同步 `ci.yml`、`scripts/build.mjs`、`Taskfile.yml`、根 README 双语、`delivery-plan.md` §3.8 / §6、本文件、`changelog.md`、产品 README、工作记忆。⑤ **变更 15 的「Phase 4 静态审查通过」结论据此收窄**：该结论只覆盖裁决 25~27 与跨文件契约，**不含安装入口**；复审另发现本阻断项并修复，CI 仍未实跑 |
| 29 | pnpm 10 依赖构建脚本白名单（`onlyBuiltDependencies`） | **根 `package.json` 显式声明 `"pnpm": { "onlyBuiltDependencies": ["esbuild"] }`，只放行 esbuild、绝不放行 node-pty**。① pnpm 10（本项目 `packageManager: pnpm@10.0.0`）默认拦截依赖 `postinstall` / `install` 脚本，打印 `Ignored build scripts` **警告**；硬错误是 pnpm 11 的 `strictDepBuilds`，本期不涉及 —— 故本条**不是又一个 CI 首步阻断**，是防御性固化，不夸大。② **放行的只有 esbuild**：`pnpm -r build` 的 client / terminal 走 Vite、server 走 esbuild API，都需要 `@esbuild/*` 原生二进制；社区有 pnpm 10 下报 `Cannot find module @esbuild/linux-x64` 的实例，显式放行消除这一不确定性。③ **绝不放行 node-pty**：裁决 23 已定「目标机不编译、CI 在独立 npm 目录预编译 6 份 `.node`」，`apps/server/build.mjs` 把 `pty.node` 的 require 重写为运行时 ABI 惰性加载，workspace 安装期根本不需要编译它；若误放行（例如本地跑 `pnpm approve-builds --all`），会在未装 `build-essential` / `python3` 的 `static-and-build` job 触发 node-gyp 编译失败。④ 配置位置：pnpm 10 读根 `package.json` 的 `pnpm` 字段；新版 pnpm 用 `pnpm-workspace.yaml` 的 `allowBuilds` / `strictDepBuilds`，**未来升级 pnpm 大版本时需迁移配置**，已列入待登记。⑤ 经独立只读复核员 `verify-phase4` 顺链核查确认裁决 28 闭合、无更靠前阻断后，主理人另就「build scripts 放行行为」补此显式约束 |
| 30 | systemd 运行身份（变更 18，纠正裁决 11） | **用户服务，定稿**。谁执行 `systemctl --user`，进程和终端 shell 就是谁，且不是 root。unit 放在 `/usr/lib/systemd/user/`，去掉 `User=` / `Group=`，不再创建 `cotfea` 系统账号。配置与数据落在该用户的 XDG 目录（默认 `~/.config/cotfea/config.json` 与 `~/.local/state/cotfea`），不落共享的 `/etc/cotfea` 或 `/var/lib/cotfea`。helper 只操作 `systemctl --user`。`loginctl enable-linger` 只写在说明里，安装程序不执行。监听地址不变。理由：用户原话「非 root 就可以」被误读成固定系统账号；他要的是启动者本人的身份 |
| 31 | 安装不依赖 Node（变更 19，收窄方案 A 的 Depends） | **deb 不 `Depends: nodejs`，`install.sh` 不调用 Node**。在线安装用 awk 解析 GitHub Release JSON。Node >= 18 仍是运行时外部依赖、不打包、不锁 22，但由**启动该用户服务的那个用户**提供，查找 PATH 以及 nvm / fnm / volta / asdf / nodenv / n，不使用 root 的 PATH。理由：sudo 安装时经常看不到 nvm/fnm 里的 Node；`Depends: nodejs` 会在没有系统 nodejs 包时让 `dpkg -i` 失败。查找范围随后由**裁决 32**补上 mise |
| 32 | mise 安装的 Node 在 systemd 用户会话里找不到（变更 21） | **`cotfea-service` 自己找 mise 的真实 Node 二进制**，不要求用户设置 `COTFEA_NODE`，也不要求写 systemd drop-in。数据目录按 `MISE_DATA_DIR`、`$XDG_DATA_HOME/mise`、`~/.local/share/mise` 依次查找；安装目录可用 `MISE_INSTALLS_DIR`。优先 `installs/node/latest/bin/node`（>= 18），否则在已安装版本里取 >= 18 的最新一个。不用 `shims/node`，因为 shim 还要调用 `mise`，而 `systemctl --user` 不会把用户 shell 的 PATH 带进来。`COTFEA_NODE` 仍是最高优先级，不可用时不回退。不 source 登录 shell，不改变服务运行身份。软件版本保持 `0.2.0`，`API_VERSION` 仍是 `v1` |
| 33 | `cotfea-service update`（变更 22） | **一条命令只更新一个包**：`update server` 或 `update client`。用 `install.sh --print-latest` 比较该包的已安装版本和最新已发布 tag。相同则不重装不重启；本地更新则不降级。更旧才用 `install.sh --online` 安装那一个包并校验 `SHA256SUMS`。没有 `~/.local` 安装。普通用户下由 `update` 自己请求 sudo 写 `/usr`，并事先说明会要密码；sudo 缺失或失败则停止。安装成功后只 `daemon-reload` 并 restart 那一个服务，不 enable、不 enable-linger。日常命令仍拒绝 root（退出码 78）。`update` 自己以 root 跑完安装时不调用 `systemctl --user`。不把 Node 引入安装或更新。软件版本保持 `0.2.0` |

## 2.1 变更 8-5：Node 运行时定位的技术分析（变更 9 已定稿：方案 A）

用户质疑：「node 为什么要锁定 22？另外 node 不是外部环境吗？打包会把
node 打进去吗?」——**质疑成立**，此前文档把「锁 22」当成默认事实，未说明来源。

**「锁 22」不是项目刚需，是两个技术选择的副作用**：

1. `node:sqlite` 在 Node **v22.5.0** 才加入，且长期实验性（v22.13.0 / v23.4.0
   起才免 `--experimental-sqlite` flag，v25.7.0 才进入 Release Candidate）；
   低于 22.5 无该模块 → 想用内置 SQLite 就得要求 Node ≥ 22.5。
2. `node-pty` 是 C++ 原生模块，`.node` 与 Node ABI 绑定；deb 内预编译二进制
   必须与运行时 Node 大版本一致 → 需要固定构建期 Node 版本。

**「Node 是不是外部环境」——两种都成立，取决于打包策略**（正是旧 README
待确认清单 #12 未定项）：

| 策略 | 说明 | 与本项目的冲突 |
|---|---|---|
| **外部环境**（`Depends: nodejs`） | deb 只打自己的代码，符合发行版惯例、包最小 | Debian 12 官方源 `nodejs` 是 **18.19.0**、Ubuntu 22.04 是 **12.22.9**，都远低于 22.5 → `node:sqlite` 直接不可用；`node-pty` 的 `.node` 要跟着系统 Node 大版本走，一个 deb 无法同时匹配不同发行版 Node |
| **vendor 进包**（旧默认，作废） | 版本与 ABI 完全可控、`node:sqlite` 能用 | 两包各 +~30MB，与「外部环境」直觉冲突 |

**「打包会把 node 打进去吗」——旧文档默认写的是「会」（两包各 vendor 一份
Node 22），该默认已由本次质疑推翻，改为待拍板项。**

**主理人推荐**：本期账号库只有 1 个管理员（用户名 + scrypt 哈希 + salt）、
只在初始化写一次，SQLite 属过度设计。顺带**退回纯 JS 原子 JSON 文件**
（`writeFile` + `rename` 原子替换，配 `init.lock` O_EXCL 并发锁）→ 不挑 Node
版本 → Node 可作外部环境、deb 不 vendor → 不再锁 22，只声明一个最低 LTS。
唯一剩下的原生依赖 `node-pty` 仍需单独处理 ABI（CI 按目标发行版系统 Node
大版本编译对应 `.node`，或装机时现场 rebuild）。

**变更 9（2026-11-27）已定稿：采纳方案 A。B / C 作废。**

| 方案 | 内容 | 处置 |
|---|---|---|
| **A（已采纳）** | Node 外部环境 + 纯 JS 原子 JSON 账号库 + `node-pty` 由 CI 按目标 Node 大版本编译；**不打包 Node**。当时还写了 `Depends: nodejs (>= 18)`，**裁决 31 已去掉这一行** | ✅ 定稿：不锁 22、不用 `node:sqlite`，账号库 `writeFile` + `rename` + `init.lock` O_EXCL。安装不 Depends nodejs |
| B | Node 外部环境，要求用户先按 NodeSource 装 Node 22，保留 `node:sqlite` | ❌ 作废：多一步手工装 Node，违背开箱即用 |
| C | vendor Node 22 进包（旧默认），保留 `node:sqlite` | ❌ 作废：包体积 +30MB×2，与「外部环境」冲突 |

> 随之作废：「Node 22 + node:sqlite」不再作为既定事实；根 README 技术栈表、
> `requirements.md` §9 #2 / #18 已按方案 A 改写。
> **已知限制（如实标注）**：Debian 12 官方源 Node 18.19.0 满足 `>= 18`；
> Ubuntu 22.04 官方源仅 12.22.9 不满足 → 该平台需 NodeSource 或改用 Ubuntu 24.04，
> 属运行时前提依赖、不计入「0 改配置」。`node-pty` 是否基于 N-API（跨 Node 大版本
> ABI 稳定）由架构侧核实后定 CI 编译矩阵。

## 3. 技术选型：被否决的备选方案

| 领域 | 选择 | 被否决备选 | 否决理由 |
|---|---|---|---|
| 后端框架 | Hono on Node（TS）：`hono` + `@hono/node-server` 1.x + `@hono/node-ws`（底层 `ws`）。**上一选型是 Fastify 4** | NestJS / Express / 原生 http | 2026-11-28 由 Fastify 4 换为 Hono，HTTP 行为与冻结约束不变（只出 `/api/*`、默认 `127.0.0.1:8081`、esbuild 单文件 `dist/server.mjs`）。不用 `@hono/node-server` 2.x：该大版本要求 Node ≥ 20，与「Node 外部环境、运行时 >= 18、不锁 22」冲突；1.x 仍支持 Node 18.14.1+，WebSocket 走 Hono 文档中的 Node 路径 `@hono/node-ws`。升级握手期间 CORS 不改响应头，避免与 `upgradeWebSocket` 冲突。NestJS / Express / 原生 http 的原否决理由不变 |
| 前端框架 | Vue3 + TS + Vite 8（Rolldown + Oxc）。**上一选型是 Vite 6** | React / Svelte | 团队已定 Vue；SFC 更适合桌面壳组件化，避免双栈。2026-11-28 工具链升到官方 Vite 8，不改用 Rsbuild 或其他并行工具链；终端仍是 client 运行时动态加载的自包含 bundle |
| 窗口状态层 | 框架层自研 WindowManager + Pinia（变更 12 起统一实现拖拽 / 层级 / 焦点 / 任务栏恢复） | 第三方窗口库（vue-winbox / GoldenLayout）/ 组件自管窗口 | 第三方库体积大、样式与桌面壳耦合、窗口状态主权外泄；组件自管则层级 / 焦点 / 最小化恢复无法跨应用统一。**变更 12 后这些能力由框架层交付，但主权仍不下放给组件** |
| 构建 | Vite 8（Rolldown + Oxc）出静态；esbuild 把后端 bundle 成单 `dist/server.mjs`（附同内容 `dist/index.mjs` 别名，兼容 `scripts/build.mjs` 候选列表）。**上一选型前端是 Vite 6** | Webpack / tsc 直出 | Webpack 配置重、慢；tsc 不 bundle 需带整棵 node_modules、冷启 require 链长。Vite 8 只替换前端构建器（Rolldown 打包、Oxc 转换/压缩）；后端仍是 esbuild，不把 Node 打进 deb |
| 会话方案（变更后） | Bearer token + 开箱即用来源校验 | HttpOnly Cookie + SameSite=Strict（旧）/ client 侧 BFF 转发 / CORS 白名单默认全拒 | 前后端分离且 client 后续要多 server，Cookie 跨站不成立；BFF 使 client 变重、多 server 路由复杂；**「默认全拒 + 需显式配置」违背变更 8-7 开箱即用** |
| WS 鉴权 | 建连后**首帧认证消息** | token 放 WS query / 一次性 ticket | 「token 不进 URL」是硬约束；ticket 增加服务端状态与吊销复杂度 |
| 密码哈希 | `node:crypto.scryptSync`（随机 salt + timingSafeEqual） | argon2 / bcrypt / MD5 | argon2、bcrypt 需原生编译或纯 JS 慢实现；MD5 / 明文禁止；scrypt 零依赖、内存硬、内置 |
| 本地存储 | **已定稿（变更 9 / 方案 A）**：纯 JS 原子 JSON（写临时文件 + rename，配 `init.lock` O_EXCL），不用 SQLite / `node:sqlite` | `better-sqlite3` / `node:sqlite` / sql.js(WASM) | better-sqlite3 需 build-essential + python3 编译、ABI 随 Node 升级易碎；`node:sqlite` 需 Node ≥ 22.5 且实验性，与系统 Node 18/12 不兼容；sql.js 每次全量 dump、崩溃一致性差。本期账号库仅 1 管理员、只在初始化写一次，SQLite 属过度设计 |
| 终端实现 | `node-pty`（或同类）+ WebSocket | 系统 `script` / `login` + stdio 管道 | 非真 TTY、交互性差，不满足「系统内完整 shell」 |
| 进程管理 | systemd 用户服务（`systemctl --user`，Type=simple, Restart=on-failure） | 系统级 unit + `User=cotfea`（裁决 11，已被裁决 30 取代）/ pm2 / supervisor / Docker | 固定系统账号不是「谁启动就是谁」。额外守护进程吃内存且与 service 语义重复；Docker 本期不做 |
| 打包 | `scripts/build.mjs` + `dpkg-deb --build` | fpm / electron-builder | fpm 需 Ruby 工具链；electron-builder 面向 Electron 桌面应用，语义错配且体积大 |
| 命令管控 | **本期不做**（变更 8-4）：不设白 / 黑名单、不做审计日志、不设超时 / 并发上限，仅保留关窗即杀 | 命令白名单 / 黑名单 / 命令审计 / 空闲超时 / 并发上限 | 用户明确「目前不做这方面的考量」；登录即宿主机 shell，名单只给假安全感；本期保持最简，安全边界靠非 root 账号 + 回环监听 + token 鉴权 |
| Node 运行时 | **已定稿（变更 9 / 方案 A，裁决 31 收窄，裁决 32 补上 mise）**：外部环境、deb 不 vendor、不锁 22、**不 Depends: nodejs**。启动用户的环境提供 Node >= 18，含 mise 数据目录里的真实二进制 | 两包各 vendor 一份 Node 22（旧默认，作废）；安装期 `Depends: nodejs`（已被裁决 31 取消） | vendor 与「外部环境」冲突。安装期 Depends 会把 sudo 看不到的 nvm/fnm Node 挡在 `dpkg -i` 之外。见 §2.1 |

## 4. 真实 shell 引入的连带代价（已记录）

1. `node-pty` 原生模块需 `build-essential + python3` 编译，amd64 / arm64
   双架构 deb 各带对应 `.node`（与 `better-sqlite3` 同类坑）。
2. **登录 CotfeaOS = 获得该 server 宿主机的命令执行能力**；README 必须显式警示，
   参照 mingle-cli「未经 opt-in 不接管系统」的思路。
3. 原「不开 CORS」「token 不进 URL」需与 WS 鉴权重新协调（首帧认证）。
4. 终端连当前选中 server 的 shell，切 server 不复用终端会话。
5. PTY 生命周期（变更 8-3 改写）：**关窗即杀 PTY 进程组**，无空闲超时、
   无兜底回收线程；命令审计 / 并发上限本期不做（变更 8-4）。
6. 资源目标（常驻 RSS / 冷启时间）需按每 PTY 额外开销重算【待确认】。
7. （变更 9 已定稿）方案 A 下 `node-pty` 的 `.node` 必须与目标发行版系统
   Node 大版本一致，CI matrix 按 Node 版本 × 架构出产物（或装机时现场
   rebuild）；N-API 跨 Node 大版本兼容性由架构侧核实后定编译矩阵。

## 5. 风险清单（初稿，交付方案时补全四列表）

| 风险 | 概率 | 影响 | 应对 |
|---|---|---|---|
| 真实 shell 扩大攻击面（XSS / token 泄露 → 宿主机命令执行） | 中 | 高 | **用户服务且拒绝 root（裁决 30）**、server 仅监听 `127.0.0.1` + 使用者自行反代、Bearer 长期 token + 首帧 WS 鉴权、Origin 校验、关窗即杀、README 警示。注：命令审计 / 超时 / 并发上限本期不做。shell 的权限等于启动服务的那个用户 |
| `node-pty` 原生模块双架构编译失败 / ABI 碎裂 | 中 | 高 | CI matrix 双架构按目标 Node 大版本编译、deb 自带对应 `.node`、构建失败即阻断 release。**变更 8-5 后不再写「固定 Node 22 LTS」**，具体版本随第 5 条拍板 |
| 双包版本错配（client vX 连 server vY） | 中 | 中 | **裁决 25 修订**：本期只定义 API 版本契约 `/meta` 返回 `apiVersion` + `minClientVersion` 作架构预留，**不做握手门禁、不做不兼容报错**；兼容跨度与门禁列后续迭代 |
| 需求继续变更导致返工 | 中 | 中 | 基线定稿前冻结流水线；变更必须走 changelog + 受影响分册同步 |
| 本机无法实跑构建验证 | 高 | 中 | 交付物只落盘；Linux 侧验证步骤写全，CI 作为唯一实际验证入口 |
| 窗口状态主权下放给组件导致后续分裂 | 低 | 中 | 契约冻结「状态归框架层」；**变更 12 后拖拽 / 层级 / 焦点 / 任务栏恢复由 WindowManager 统一实现**，组件仍只读 `ctx.window`；终端参考实现强制体现 |
| `docs/` 与代码不同步 | 中 | 低 | 同步维护约定 + 后续 CONTRIBUTING.md 复述 |
| token 长期有效无过期，泄露后长期可用（变更 8-2 引入） | 中 | 中 | 登出即删服务端会话；README 警示「token 等同长期凭据」；server 仅回环监听由反代控制暴露面；后续迭代再考虑有效期 / 轮换（本期明确不做） |
| Node 作外部环境导致 `node:sqlite` 不可用 / `.node` ABI 不匹配（变更 8-5） | 中 | 中 | **变更 9 已定稿方案 A**：纯 JSON 账号库消除 SQLite 依赖；`node-pty` 按目标 Node 版本编译；N-API 跨版本兼容性由架构侧核实后定编译矩阵 |
| 开箱即用与回环监听 / 反代并存时 CORS 机制选型不明（变更 8-7） | 中 | 中 | 列出 3 个候选机制，实现期由架构侧选型并满足「0 手工改配置」约束 |

## 6. 【待确认】汇总

以 [README.md](README.md)「待确认清单」为准（变更 9 后已定稿项全部关闭，
仅剩实现期 / 后续迭代开放项）。**原两项「无默认值、必须决策」已由变更 8 关闭**：

- Bearer token 有效期 / 刷新 / 注销失效 → **长期有效**（裁决 12）。
- PTY 回收超时阈值与兜底策略 → **关窗即杀，无阈值 / 兜底**（裁决 13）。

**变更 9（2026-11-27）已定稿关闭（2 项）**：

1. **变更 8-5：Node 运行时定位与连带存储选型** → **方案 A**：Node 作外部环境，
   **不 vendor Node、不锁 22**；账号库退回
   **纯 JS 原子 JSON**（`writeFile` + `rename` + `init.lock` O_EXCL），不用
   `node:sqlite` / SQLite；`node-pty` 的 `.node` 由 CI 按目标 Node 大版本 ×
   amd64/arm64 编译并随对应 deb 携带。deb 的 `Depends: nodejs (>= 18)` 已由**裁决 31** 取消。
2. **变更 8-7：开箱即用的具体机制** → **交架构侧实现期选型**，硬约束不变：
   装完起服务后除首次填 server 地址外 0 条手工改配置、不要求手工编辑 CORS
   白名单文件。候选：默认放行同主机 origin / client 同源反代 `/api/*` /
   首次 setup 登记 origin。Bearer token 是真正鉴权边界。
   **已知限制**：Ubuntu 22.04 官方源 Node 12.22.9 不满足 `>= 18`，需 NodeSource
   或改用 Ubuntu 24.04（运行时前提依赖，如实标注、不隐瞒）。

其他仍待确认口径：CSP 粒度、`serverId` 生成规则、`apiVersion` minor 兼容跨度、
pnpm/corepack 离线构建
可行性、资源目标实测（arm64 板）、后续四组件是否仅图标占位、`init.lock`
与纯 JSON 账号库的落地细节（随第 5 条拍板）。

> 「产品文档是否全量双语」已由 2026-11-27 的文档语言约定定稿关闭：
> 产品文档统一中文，不再作为待确认项（见第 10 条裁决）。
>
> **「最小化窗口无恢复入口」（产品 README 待确认 #9）已由变更 12 / 裁决 24
> 推翻**：任务栏 / Dock 恢复纳入本期，窗口升级为完整桌面窗口系统；后续增强
> 仅保留「窗口布局持久化」。
>
> 「是否单列 `docs/architecture/`」仍开放，但架构裁决暂并入本文件。

## 7. 环境限制

本机运行时无法启动外部进程（Bash `0xC0000005`；PowerShell 启动原生进程
`AccessViolationException`），文档与骨架只能落盘、不能实跑构建。
本机 Node 22.22.2 / npm / corepack 在 PATH，pnpm 未安装（CI 用 corepack 启用）。
**注意**：本机 Node 版本是开发环境事实，不代表目标机系统 Node 版本；目标机
Debian 12 / Ubuntu 22.04 官方源 Node 分别为 18.19.0 / 12.22.9（见 §2.1）。
