# 需求变更记录

> 同步维护：每次需求变更在同一变更内追加条目，并同步
> [requirements.md](requirements.md) 与受影响分册。裁决与被否决方案另见
> [decisions.md](decisions.md)。

## 2026-11-27 · 初始需求（v1）

- 基于 Linux 的开源 Web 桌面项目，从最简功能框架起步。
- 项目默认英文 README，同时中文 README，参照 `AgentsRepos/mingle-cli` 形式。
- monorepo，组件以子 repo 形式存在，子组件各自 README 与源码工程。
- 框架只含：首次登录强制设置用户名和密码、用户登录（用户名 + 密码）；
  其他组件后续逐步推进（系统设置 / 文件管理 / 下载管理 / 应用管理）。
- 框架服务需提供 service（参照 mingle-cli）；release 需提供 deb 包。
- Phase 0 确认：本轮交付 = 方案 + 可运行骨架；技术栈 Node.js + Vue3/TS；
  单仓内独立工程目录；首期 = 认证流程 + 最小桌面壳。

## 2026-11-27 · 变更 1：终端组件与多窗口

- 明确「服务」与「桌面」是**两个独立工程**。
- 桌面需支持多窗口；新增组件「终端」随框架一并搭建：桌面图标点击打开窗口，
  右上角 最大化 / 最小化 / 关闭 按钮点击执行对应操作。
- 终端能力初定为前端伪终端；多窗口深度 = 基础多窗口（多开 + 三按钮生效，
  不做拖拽 / 层级 / 任务栏恢复）。
- 影响：桌面壳从「最小占位壳」升级为「登录 + 窗口系统 + 一个真实组件」。

## 2026-11-27 · 变更 2：两个安装包与多 server

- 服务和桌面改为**两个安装包**（server / client 形式），client 后续需支持多个 server。
- 确认：client 自带轻静态服务；**每个 server 各自独立登录**（独立账号库 /
  初始化 / 会话，不做 SSO）；多 server 本期**仅架构预留**（`serverId` 键控）。
- 裁决作废：单 deb、server 同源托管前端、Cookie HttpOnly + SameSite=Strict +
  不开 CORS、否决 JWT 的旧理由、静态资源不拦截、二工程目录树。
- 影响：前后端分离、跨域鉴权、release 需产出两个 deb。

## 2026-11-27 · 变更 3：终端改真实 shell

- 终端组件需要**真实 shell**，可使用系统内完整 shell（bash / fish）。
- 确认：shell = 固定 bash + 配置文件可改（本期 UI 不露出）；
  运行身份 = **service 以哪个用户执行就是哪个用户身份**，不做账号映射 / 切换 / sudo 包装。
- 裁决作废：前端伪终端、预设命令回显、不接 PTY / WS、终端无后端接口、
  Out of Scope 里的「真实 shell / WS+PTY」。
- 影响：终端变为 client 窗口 + server PTY/WS 的双侧全栈组件；引入原生模块
  双架构编译；登录即获得宿主机命令执行能力；新增 AC-17 ~ AC-21 验收方向。
- 主理人指令：**流水线暂停，需求稳定后再动手**。

## 2026-11-27 · 变更 4：产品文档目录

- 新增 `docs/product/`，与代码同仓、同步维护；本会话三轮需求变更作为首批内容登记。
- 明确「当前目录即工程目录」：`docs/product/` 直接建在仓库根下，不嵌套项目名目录。
- 本轮**仅解除「产品文档」的暂停**：Phase 1→4 与代码骨架仍暂停。
- 场景侧登记 v2 作废条目与 v3 新增验收 AC-17 ~ AC-21，已并入
  [acceptance.md](acceptance.md)；两位成员转入待命。

## 2026-11-27 · 过程事件：架构侧 v2 回传（旧范围，不作定稿）

- 梁承宇回传架构方案 v2。**经核对该版实际是更早范围**：单 deb + server 同源
  托管 Vue 静态资源 + Cookie `cotfea_sid` + 不开 CORS + 纯 JS 原子 JSON 存储 +
  `apps/{server,desktop,terminal}` 命名 + 终端「路径 A 纯前端窗口 / 路径 B
  WS+PTY」两路径并列，且把「是否真实 shell」「多窗口深度」标为阻塞待确认。
  → 既未纳入变更 2（两个 deb / Bearer token / CORS），也未纳入变更 3（真实 shell）。
- **不作定稿、不采信**：单 deb、同源托管、Cookie / 不开 CORS、纯 JS JSON 存储、
  终端路径 A、任务栏 / Dock 最小化恢复（超出用户选的「基础多窗口」）。
- 与 v3 不冲突的**局部可复用件**已登记到 [decisions.md](decisions.md)
  「架构侧 v2 复用 / 作废登记」：框架层 WindowManager、manifest v1、窗口四态
  状态机、scrypt + timingSafeEqual、`init.lock` O_EXCL 并发锁、helper 七子命令、
  `dpkg-deb` 打包、路径 B 的 WS 安全分析骨架。
- 流水线仍暂停（本轮仅产品文档动手）；架构侧已确认「已暂停待命」。

## 2026-11-27 · 变更 5：明确窗口与终端为本期实现项

- 用户确认「**本期 窗口 和 终端 是需要实现的**」，即二者不是占位、不是后续迭代、
  不是只做契约骨架，必须交付可运行实现。
- `requirements.md` §6 新增「实现状态」声明：窗口须交付可运行的 WindowManager
  （实例注册表 + 四态状态机 + 三按钮真实生效）；终端须交付 client xterm.js 窗口
  + server PTY/WS 端点的真实 shell 组件。
- `acceptance.md` 通过标准补注：AC-12 / AC-13（窗口）与 AC-17 ~ AC-21（终端）
  为**实现项**验收，不得以「占位 / 契约骨架 / 后续迭代」替代通过。
- `decisions.md` 主理人裁决表补第 9 条固化本确认。
- 处置：按**范围确认**同步文档；交付流水线仍按「需求稳定后再动手」保持暂停，
  本轮未开始实现、未写任何骨架代码。

## 2026-11-27 · 变更 6：文档语言约定定稿（三层分离）

- 用户确认「**产品文档可以用中文；项目根文档需要默认英文、可切换中文**」。
- 落地为三层约定，写入 `requirements.md` §3 与 `decisions.md` 第 10 条裁决：
  | 层级 | 约定 |
  |---|---|
  | 产品文档 `docs/product/` | 统一中文，不做双语切换；`README.md` 即中文主索引 |
  | 项目根文档（仓库根） | `README.md` 英文默认 + `README.zh-CN.md` 中文 + 顶部 `English · 简体中文` 切换，参照 mingle-cli |
  | 组件工程文档 `apps/*/` | 沿用双语（各独立工程自带） |
- 具体文件调整：
  - `docs/product/README.md` 由英文索引**改写为中文主索引**，去掉顶部
    `English · 简体中文` 切换，新增「文档语言约定」表；待确认清单删去
    「产品文档是否全量双语」一项（已定稿关闭）。
  - **删除** `docs/product/README.zh-CN.md`（产品文档目录不再需要中文副本）。
  - 全部分册清理旧引用：`decisions.md` §6 链接改指 `README.md` 并注明该项已关闭；
    `changelog.md` 待登记项移除「产品文档是否全量双语」；
    `requirements.md` §9 第 11 项改为「文档语言（已确认）」。
  - `acceptance.md` AC-16 中「根 README 顶部 `English · 简体中文` 切换」保持不变
    （该条针对项目根文档，仍有效）。
- 处置：仅同步产品文档；流水线仍暂停。

## 2026-11-27 · 变更 7：创建项目根文档（双语）

- 用户要求「根目录中应该存在英文 README 描述项目说明，同时配有中文 README」。
- 创建 `README.md`（英文默认）与 `README.zh-CN.md`（中文），顶部
  `English · 简体中文` 互相切换，参照 mingle-cli 形式。
- 内容：项目一句话定位、状态（基线 v3 待定稿 / 文档先行）、本期交付内容
  （两个 deb、初始化与登录、基础多窗口、真实 shell 终端、每 server 独立、
  双架构 release）、技术栈表、仓库结构、文档语言约定、安全须知
  （终端 = 宿主机命令执行，shell 身份 = service 运行用户）、
  Linux 验证步骤（计划中，本机未实跑）、MIT 许可说明。
- 同步修正产品文档过期表述：`docs/product/README.md` 与 `requirements.md` §3
  中「根文档属后续骨架、本期尚未创建」改为「根文档已创建」。
- 处置：仅文档；实现流水线仍暂停，未写任何骨架代码。
- 注：本机 `Remove-Item` / Bash 启动子进程触发 `AccessViolationException`，
  删文件改用纯 .NET `[System.IO.File]::Delete()`（已记入工作记忆）。

## 2026-11-27 · 变更 8：动手前 7 条决策

> 用户针对「动手之前有哪些问题需要我来决策的」给出 7 条答复。其中
> 1/2/3/4/6/7 为明确决策，第 5 条是**技术质疑**、需再拍板一次。
> **处置：仅同步产品文档与根文档；实现流水线仍暂停，未写任何骨架代码。**

### 七条决策与落地口径

| # | 用户原话 | 落地口径 |
|---|---|---|
| 1 | 非 root 就可以 | systemd `User=cotfea` 非 root 专用账号**定稿**，关闭「要 root 需明确」开放口；两包共用 |
| 2 | 先不增加复杂度，没有有效期，或者长期有效 | Bearer token **长期有效**：无过期 / 无刷新 / 无自动失效；仅登出或删账号失效；server 持久化 token 到数据目录、**服务重启后仍有效**；不做轮换 / 黑名单 |
| 3 | 关窗就杀 | 关窗 / WS 断连 / 刷新 / 网络中断 → 立即 `kill` **PTY 进程组**（含子进程）确保无孤儿；**不设空闲超时、不设延迟宽限、不做兜底回收线程** |
| 4 | 目前不做这方面的考量 | 本期**不引入终端安全增强策略**：命令白 / 黑名单、命令审计日志、空闲超时回收、并发 PTY 上限**全部不做**；仅保留必要鉴权边界（未登录 WS 握手拒绝、首帧 token 认证、Origin 校验、token 不进 URL、关窗即杀）。**AC-21 作废** |
| 5 | node 为什么要锁定 22？另外 node 不是外部环境吗？打包会把 node 打进去吗? | **质疑成立，重新决策中**，见下「第 5 条技术分析」 |
| 6 | 127.0.0.1 吧，使用者自行反代 | server 默认**仅监听 `127.0.0.1:8081`**，不直接暴露局域网；对外由使用者自行反代；绑定地址可配 |
| 7 | 开箱即用 | 装完起服务后**除首次在页面填 server 地址外 0 条手工改配置**；CORS 不得要求手工编辑白名单文件。与 `requirements.md` §1 成功标准一致，**旧「默认拒绝任意来源、需显式配置 client 地址」作废** |

### 第 5 条技术分析（核实后的事实）

- **「锁 22」不是刚需，是两个技术选择的副作用**：
  1. `node:sqlite` 在 Node **v22.5.0** 才加入，长期实验性（v22.13.0 / v23.4.0
     起才免 `--experimental-sqlite` flag，v25.7.0 才进入 Release Candidate）；
     低于 22.5 无该模块。
  2. `node-pty` 是 C++ 原生模块，`.node` 与 Node ABI 绑定 → deb 预编译二进制
     必须与运行时 Node 大版本一致，需固定构建期版本。
- **「Node 是不是外部环境」取决于打包策略**（旧 README 待确认 #12 未定项）：
  外部环境（`Depends: nodejs`）符合发行版惯例、包最小，但 **Debian 12 官方源
  `nodejs` = 18.19.0、Ubuntu 22.04 = 12.22.9**，都远低于 22.5 → `node:sqlite`
  不可用；vendor 进包则版本可控但每包 +~30MB 且违背「外部环境」直觉。
- **「打包会把 node 打进去吗」**：旧文档默认写的是「会」（两包各 vendor 一份
  Node 22），该默认已由本次质疑推翻。
- **主理人推荐（待拍板）**：本期账号库仅 1 管理员、只在初始化写一次，SQLite
  属过度设计 → 退回**纯 JS 原子 JSON 文件**（`writeFile` + `rename`，配
  `init.lock` O_EXCL）→ 不挑 Node 版本 → Node 可作外部环境、deb 不 vendor →
  **不再锁 22**。唯一剩下的 `node-pty` 单独处理 ABI。
  三候选：**A（推荐）** 外部环境 + 纯 JSON + CI 按目标 Node 版本编译 `.node`；
  **B** 外部环境但要求先装 NodeSource 的 Node 22（违背开箱即用）；
  **C** vendor Node 22 进包（旧默认）。

### 同步落盘清单

- `requirements.md`：§4 端口改 `127.0.0.1`、§4 补非 root、§5 认证改
  长期 token + 开箱即用、§7 生命周期改「关窗即杀」、§7 安全删审计 / 超时 /
  并发上限、§7 契约改来源校验、§8 补「明确不做」项、§9 表重排（新增 14~18
  项与已确认标记）、**新增 §11「变更 8：动手前 7 条决策」**（含 §11.2 Node
  技术分析与三候选、§11.3 开箱即用机制边界）。
- `decisions.md`：§1 作废清单补变更 8；§1.1 把「纯 JS 原子 JSON 作废」改为
  「重新评估中」；§2 裁决表新增 **11~16** 条；**新增 §2.1 Node 技术分析**；
  §3 本地存储 / 会话 / 命令管控 / Node 运行时四行改写；§4 第 5 条改写 + 新增
  第 7 条；§5 风险清单应对列改写并新增 3 条风险；§6 待确认汇总关闭原两项
  「必须决策」、列出新的 2 项待拍板；§7 补目标机 Node 版本说明。
- `docs/product/README.md`：状态段补变更 8 说明；**待确认清单重排**
  （16 项 → 19 项，✅ 已确认 / ⏳ 待拍板 / 【待确认】 三态）；补目标机 Node
  版本注记。
- `acceptance.md`：AC-1 补非 root、AC-7 改开箱即用、AC-8 补服务重启保持、
  AC-16 补回环监听、**AC-18 改「关窗即杀、无阈值」**、**AC-21 作废**、通过
  标准门槛改为 AC-1~13 + AC-15~20、安全类列表去掉 21。
- `user-stories.md`：首次旅程第 2/3/5/9 步同步、故事 5 补长期有效、新增故事
  11（开箱即用 + 非 root + 回环反代）、验收边界删「审计日志可检出」并改写
  命令管控边界。
- `roadmap.md`：阶段一 / 四去掉「CORS 白名单 / 审计」表述、接入契约第 1 条
  改开箱即用来源校验、**新增阶段六「终端安全增强」**（本期不做的项目化排期）。
- 根 `README.md` / `README.zh-CN.md`：技术栈表 Server / Storage 行改为待决策
  表述并加 note、交付内容补回环监听 + 自行反代、安全须知把非 root 改为定稿、
  Linux 验证步骤删去手工编辑 `cors.allowedOrigins` / `defaultServerUrl` 两行。
- 工作区记忆 `.workbuddy/memory/2026-11-27.md` 追加变更 8。

### 仍待拍板（2 项）

1. **变更 8-5**：Node 运行时定位与连带存储选型（方案 A / B / C）。
2. **变更 8-7**：开箱即用的具体机制（默认放行同主机 client origin / client
   同源反代 `/api/*` / 首次 setup 登记 origin），实现期可由架构侧选型。

> 未拍板前，「Node 22 + `node:sqlite`」一律视为待决策，不据此写实现代码。

## 2026-11-27 · 变更 9：基线定稿（v3.1）与解除暂停

- 用户「**可以，动手吧**」= 采纳主理人推荐的**方案 A** + 「开箱即用机制交架构侧
  实现期定」，并**解除实现暂停**。基线由「v3 待定稿」升为 **v3.1 已定稿**。
  > **历史状态覆盖声明**：变更 1~8 条目及其「同步落盘清单」中出现的「仍暂停」
  > 「待拍板」「待定稿」「待决策」「仍待拍板 2 项」「未拍板前」等字样，均为
  > **当时状态的历史记录**，不是当前状态；当前一律以本变更 9 为准。
- 变更 8 遗留的 2 项待拍板按推荐定稿关闭：

  | 项 | 定稿 |
  |---|---|
  | Node 运行时定位（8-5） | **方案 A**：Node 作外部环境，deb `Depends: nodejs (>= 18)`、**不 vendor Node**、**不锁 22**；账号库退回**纯 JS 原子 JSON 文件**（`writeFile` + `rename` + `init.lock` O_EXCL），不用 `node:sqlite` / SQLite；`node-pty` 的 `.node` 由 CI 按目标 Node 大版本 × amd64/arm64 编译并随对应 deb 携带 |
  | 开箱即用机制（8-7） | **交架构侧实现期选型**，硬约束不变：装完起服务后除首次填 server 地址外 **0 条手工改配置**、不要求手工编辑 CORS 白名单文件。候选：默认放行同主机 client origin / client 同源反代 `/api/*` / 首次 setup 登记 origin。Bearer token 是真正鉴权边界，server 回环监听 + 反代层是网络边界 |

- **如实标注的已知限制（方案 A 的代价，不隐瞒）**：Debian 12 官方源
  `nodejs` = 18.19.0 满足 `>= 18`；Ubuntu 22.04 官方源 = 12.22.9 **不满足**，
  该平台需先启用 NodeSource 装 Node ≥ 18（或改用 Ubuntu 24.04）。这是**运行时
  前提依赖**，不计入「0 改配置」；README 与交付方案必须显式写出。
  `node-pty` 的 N-API / ABI 跨版本兼容性由架构侧核实后定编译矩阵。
- **作废口径最终确认**：「Node 22 + `node:sqlite`」「两包各 vendor 一份 Node」
  「CORS 默认全拒 + 显式配置」「Bearer token 有效期待定」「PTY 超时回收 + 兜底」
  「命令审计 / 白黑名单 / 并发上限」全部作废；AC-14、AC-21 作废。
- **流水线解除暂停**：Phase 1→4 重跑 —— 场景侧 / 架构侧按 v3.1 基线重做定稿
  产出 → 主理人合成《项目交付方案》→ 落盘可运行骨架
  （`apps/{server,client,terminal}` + `packaging/` + `scripts/` + CI + 根仓）
  → 静态验证 + Linux 侧验证步骤（本机无法实跑，CI 为实际验证入口）。
- 本轮已落盘根仓编排骨架：`LICENSE`、`NOTICE`、`.gitignore`、
  `pnpm-workspace.yaml`、根 `package.json`（`packageManager` / `engines` /
  workspaces / 编排 scripts）。
- 环境限制不变：本机无法启动外部进程，构建 / 测试不能实跑。

## 2026-11-27 · 变更 10：场景侧 v3 定稿回传与 AC 编号裁决

- 场景产品策略师许可研《场景侧 v3 定稿》回传（按基线 v3.1 整体重做，旧 v1/v2
  「前端伪终端 / 单 deb / 同源托管 / Cookie / 占位桌面壳」口径作废）。内容：
  用户画像与 9 步首次旅程、MoSCoW 故事 S1 ~ S14、可判定 AC、五阶段路线图 +
  独立增强项「终端安全增强」、验收边界与 5 项实现期待确认项。
- 已并入 `user-stories.md`（全文替换）与 `roadmap.md`（阶段总览 + 阶段六 +
  来源说明），保留「组件接入契约双侧含义」一节。
- **主理人裁决 19：AC 编号不重编**。场景侧 v3 曾把验收标准重新连续编号为
  AC-1 ~ AC-16；裁决继续沿用 `acceptance.md` 的 AC-1 ~ AC-21 体系
  （AC-14 / AC-21 作废），场景侧的**实质判定内容**映射到现有编号并补充空缺
  （开箱即用、非 root / 回环、长期会话跨重启等）。理由：6 处以上文档引用
  现有编号，重编号会造成引用断裂与返工。该映射在架构侧回传后统一合成
  《项目交付方案》时完成，`acceptance.md` 届时一并更新。
- 场景侧登记的实现期待确认项（不阻塞本期骨架）：
  1. Ubuntu 22.04 官方源 Node 12.22.9 与 `Depends: nodejs (>= 18)` 的安装
     文档措辞（变更 9 已如实标注）。
  2. **WS 未登录拒绝发生在握手层还是首帧认证后** —— 需与「token 不进 URL /
     query、仅经首帧认证消息」逻辑一致，由架构侧给统一结论。
  3. 是否随包附反代示例配置；bash 可改配置的键名；长期 token 存储形态与
     「删账号即失效」口径；purge 是否清理数据目录（建议保留）。
  4. 双侧组件接入契约的具体形式由架构侧定；应用管理是否含 apt 前端属后续迭代。
- 流水线：架构侧 v3 定稿仍在产出中；回传后主理人合成《项目交付方案》
  → 落盘可运行骨架 → 静态验证。

## 2026-11-27 · 变更 11：架构侧 v3 定稿回传与主理人裁决 20~23

- 系统架构师梁承宇《架构方案 v3 定稿》回传（10 项：两包边界、开箱即用选型、
  认证与原子 JSON 账号库、API 契约、窗口系统、PTY/WS 双侧、Node 方案 A 落地、
  打包 release、目录树、风险与 Linux 验证）。按基线 v3.1 整体重做，旧 v1/v2
  单 deb / 同源托管 / Cookie / 终端路径 A 作废。
- **主理人裁决 20 ~ 23**（详见 `decisions.md` 裁决表）：

  | 裁决 | 结论 |
  |---|---|
  | 20 | **否决架构侧一次性 ticket 方案**，坚持首帧认证消息；删除 `?ticket=` 与 `/api/terminal/v1/session`；修正 AC-19 为「首帧认证失败即关闭、不创建 PTY」 |
  | 21 | 采纳开箱即用机制 **(c)** 首次 setup 登记 Origin；抢跑风险用「先本机 setup 再反代」既有约束收敛，不新增二次确认 |
  | 22 | 采用 **WS ping/pong 探活**实现「断网也杀 PTY」，明确它不属于空闲超时 / 兜底回收线程 |
  | 23 | 采信 **node-pty 非 N-API** 结论与 6 份 `.node` 编译矩阵（每 arch 1 个 deb）；采纳 **token 存 SHA-256 指纹**；明确未初始化期公开端点白名单 |

- `acceptance.md` 按裁决 19 合并场景侧 v3 实质判定内容到现有 AC-1 ~ AC-21 编号
  （AC-14 / AC-21 作废），并按裁决 20 修正 AC-19、裁决 22 补 AC-18 探活。
- `requirements.md` §7 WS 鉴权行按裁决 20 / 22 改写（首帧认证 + ping/pong 探活，
  去掉「非 101」措辞）；§5 补未初始化期公开端点白名单。
- 新增 `docs/product/delivery-plan.md`《项目交付方案》（Phase 2 合成）。
- 流水线：Phase 3 实现由 3 个并行 worker 落盘 —— `apps/server/`、
  `apps/client/` + `apps/terminal/`、`packaging/` + `scripts/` + workflows；
  本机无法实跑构建，Phase 4 只做静态一致性审查，CI 为实际验证入口。

## 2026-11-27 · 过程事件：Phase 3 暂停与三 worker 取消（补记）

- 用户「**稍微停一下**」后，主理人用 TaskStop 取消 3 个后台实现 worker
  （`impl-server` / `impl-client` / `impl-packaging`），均返回 `cancelled`。
- **Glob 核验：3 个 worker 中止前未落盘任何实现文件**（`apps/**`、
  `packaging/**`、`scripts/**`、`.github/**` 全部无文件）。Phase 3 停在
  **零产出点**，无半成品、无需回滚；当前仓库共 16 个文件（根仓骨架 5 +
  根 README 双语 2 + 产品文档 8 + 工作记忆 1）。
- 文档侧完整保留：基线 v3.1、裁决 19~23、《项目交付方案》、acceptance.md 合并版。
- **流水线暂停位置 = Phase 3 实现之前**；团队 `cotfeaos-delivery` 保留，
  两位成员（scenario-product-manager / system-architect）已完成待命，
  3 个实现 worker 取消后需重新 spawn。等用户明确指令再继续，不自动恢复。
- 注：变更 11 末尾「Phase 3 实现由 3 个并行 worker 落盘」是当时的计划描述，
  随后的实际状态以本条为准。

## 2026-11-27 · 变更 12：窗口系统范围纠正（拖拽 / 层级 / 焦点 / 任务栏恢复纳入本期）

- 用户原话：「**多窗口 是有 拖拽移动 层级 焦点的啊，有最小化 和 层级 所以
  任务栏 恢复 应该也是有的**」。这是对「基础多窗口」裁剪的**范围纠正**，
  不是新增需求：既有「最小化 + 层级」却无恢复入口，窗口会永久丢失，逻辑不自洽。
- **主理人裁决 24**（详见 `decisions.md`）：旧「基础多窗口 = 多开 + 三按钮，
  不做拖拽 / 层级 / 焦点 / 任务栏恢复」整体作废；窗口升级为**完整桌面窗口系统**。
  据裁决 19 不重编 AC 编号，新能力并入 AC-12 / AC-13。
- **纳入本期**：标题栏拖拽移动、`activeId` + 递增 z-index 的层级 / 焦点、
  任务栏 / Dock 与最小化恢复（`v-show` 保实例、`prevState` / `prevRect`）、
  三按钮与四态状态机。
- **保留**：「状态归框架层 WindowManager、组件只读 `ctx.window`、不得自管层级 /
  焦点」——这是对状态主权的约束，不是对能力本身的裁剪。
- **仍属后续**：仅「窗口布局持久化」（跨刷新 / 服务重启保留窗口位置、尺寸、层级）。
- **Vue3 适配**（回答用户「Vue 是否适合大画幅可拖拽窗口」）：Vue 合适，风险在
  拖拽期状态与渲染策略而非框架本身。实现口径：拖拽期 DOM
  `transform: translate3d()` + `requestAnimationFrame` 节流、不逐帧写 Pinia，
  `mouseup` 一次性提交 `x/y`；最小化 `v-show` 保留实例（xterm.js / WS 不断开），
  仅 `closed` 触发 `unmount()`；第三方库最多借手势层，不接管状态主权。
- **同步落盘清单**（11 个文件）：
  - `requirements.md`：§1 成功标准、§6 实现状态块与第 4 项改写为完整窗口系统、
    §8 明确不做改为「窗口布局持久化」、§9 #5 状态管理、**新增 §12**（作废 /
    纳入表、Vue 实现约束、同步影响）、§11.4 补流水线暂停注记。
  - `acceptance.md`：来源说明补裁决 24、**AC-12 补拖拽**、**AC-13 补层级 /
    焦点 / 任务栏恢复**、裁决映射新增裁决 24、通过标准改写。
  - `user-stories.md`：顶部注记、首次旅程第 6/7 步、S5 扩为 Must 全能力、
    S14 移除「拖拽 / 任务栏恢复」、验收边界窗口段改写。
  - `roadmap.md`：顶部注记、组件接入契约第 3 条、「本期不做的窗口能力」
    改写为「本期窗口系统范围」（仅留布局持久化属后续）。
  - `decisions.md`：§1.1「顶栏任务栏 / Dock 最小化恢复」由作废改复用、
    **新增裁决 24**、§3 窗口状态层行、§5 风险行、§6 待确认汇总。
  - `delivery-plan.md`：§1 执行摘要、**§3.5 窗口系统整节重写**（能力表 +
    Vue 适配结论）、§5 验收映射、§6 验证步骤 ⑥、§8 实施计划 ② worker 口径。
  - `docs/product/README.md`：状态段改为「Phase 3 暂停 / 零产出点」并补变更 12、
    文档索引状态列、索引下说明、待确认 #9 纠正。
  - 根 `README.md` / `README.zh-CN.md`：Status 段补变更 12 与暂停状态、
    窗口条目由「Minimal / 基础多窗口」改为「Full desktop window system /
    完整桌面窗口系统」。
  - `changelog.md`（本条）、`.workbuddy/memory/2026-11-27.md`。
- **处置：仅同步文档。实现流水线仍按用户「稍微停一下」保持暂停**，
  不重启 Phase 3、不 spawn 新 worker；恢复时需按变更 12 口径重写
  `impl-client` 等 worker 的窗口部分 prompt。

## 2026-11-27 · 变更 13：解除暂停，Phase 3 实现恢复（17:37）

- 用户「**继续**」= 解除「稍微停一下」的暂停，恢复 Phase 3 实现流水线。
- **不新建团队、不重复 spawn**：按团队 runtime 恢复约定，用 `SendMessage` 以稳定名字
  唤醒 3 个 `paused / alive` 实现 worker（`impl-server` / `impl-client` /
  `impl-packaging`），让它们继续原任务并把结果回报 team-lead；两位已定稿成员
  （scenario-product-manager / system-architect）保持待命、不重复调度。
- 每个 worker 收到**自包含规格**（先读 `delivery-plan.md` / `requirements.md` /
  `acceptance.md` / `decisions.md` 四份基线 → 严格文件区域边界 → 逐条技术契约 →
  完成标准 = 文件清单 + 每文件职责 + 静态自检），并明确禁止实跑外部进程。
- **`impl-client` 的窗口部分按变更 12 / 裁决 24 全量重写**：明确「基础多窗口、
  不做拖拽 / 层级 / 焦点 / 任务栏恢复」旧口径作废，改为完整桌面窗口系统
  （拖拽 `transform` + `rAF` + `mouseup` 提交、`activeId` + 递增 z-index、
  任务栏 / Dock 恢复、`v-show` 保实例），与 `delivery-plan.md` §3.5 / §8 一致。
- 文档状态同步：本文件、[README.md](README.md) 状态段、工作记忆
  `.workbuddy/memory/2026-11-27.md` 由「Phase 3 暂停」改为「Phase 3 已恢复」。
- **本机限制不变**：worker 只落盘、不实跑构建 / 安装 / 测试；CI 仍是唯一实际验证入口。
- 待 worker 回报后进入 Phase 4：主理人静态一致性审查（API 契约、manifest 字段、
  AC-12 / AC-13 窗口能力覆盖、跨文件引用、无 ticket 遗留、无旧窗口口径残留）。

## 2026-11-27 · 变更 14：Phase 3 骨架回传与主理人裁决 25~27

- **`impl-client` 回传**（`apps/client/` 20 文件 + `apps/terminal/` 10 文件）：完整桌面窗口系统
  按变更 12 / 裁决 24 落地 —— 四态纯函数状态机、Pinia 独占实例注册表、拖拽期
  `transform: translate3d()` + `rAF` + `pointerup` 一次提交、`activeId` + 递增 `nextZ`、
  任务栏 / Dock `activateFromDock`（恢复不新建实例）、最小化 `v-show` 保实例、
  仅 `closed` 触发 `unmount()`；组件只读 `ctx.window`。补充 3 个构建必需工程文件
  （terminal 的 `vite.config.ts` / `tsconfig.json` / `env.d.ts`）与只读契约能力
  `ctx.serverBaseUrl` / `ctx.getToken()`（首帧 WS 认证所需，不赋予组件状态写权）。
- **`impl-server` 回传**（`apps/server/` 21 文件）：纯 JS 原子 JSON 账号库、scrypt、
  长期 token 的 SHA-256 指纹、首次 setup 登记 Origin、未初始化公开端点白名单、
  首帧 WS 认证失败即关闭且不创建 PTY、WS ping/pong 探活、`kill(-pid,'SIGKILL')`
  进程组回收、`node-pty` ABI 108/115/127 按 `process.versions.modules` 加载。
- **主理人独立静态核验**（不采信 worker 自检）：抽查 `stores/window.ts`、
  `WindowHost.vue`、`Desktop.vue`、`terminal/xterm/ws.ts`、`server/terminal/ws.ts`、
  `server/routes/setup.ts`、`scripts/build.mjs`、`apps-registry.ts`、`manifest.json`，
  确认窗口四项能力均有可运行实现、WS URL 无 query 凭据、ABI 路径与打包拷贝链路闭合
  （`apps/terminal/dist/index.js` → `/usr/share/cotfea-client/apps/terminal/` →
  `manifest.entry`）。同时发现 3 个 worker 直连共识未覆盖的缺陷并裁决：

  | 裁决 | 结论 |
  |---|---|
  | 25 | **本期不做版本门禁**。`/meta` / `/setup/status` 仍返回 `apiVersion` + `minClientVersion` 作架构预留（AC-1），但 client 不加 `X-Cotfea-Client-Version` 头 / 前端提示、server 不加 426 / 409 拒绝、CI 不加冒烟断言。AC-1~21 未覆盖、变更 8-2「先不增加复杂度」、`decisions.md` §6 把兼容跨度列为【待确认】后续项、`delivery-plan.md` §7「门禁」只是风险应对方向 |
  | 26 | **全仓软件版本统一 `0.1.0`**。`3.1` 是需求基线文档号而非软件版本；`apps/server/src/config.ts` 的 `SERVER_VERSION` / `MIN_CLIENT_VERSION`、`apps/server/package.json`、`test/auth.test.mjs` 断言中的 `3.1.0` 全改 `0.1.0`，`API_VERSION='v1'` 不变。理由：`MIN_CLIENT_VERSION='3.1.0'` 会在未来启用门禁时把 `0.1.0` client 全部误判为过旧 |
  | 27 | **client unit `ExecStart=/usr/bin/env node /usr/lib/cotfea-client/serve.mjs`**。systemd 硬性要求首个 token 绝对路径（`ExecStart=node` 不可行），但 §3.7 禁止硬编码 Node 路径；`/usr/bin/env` 是绝对路径、`node` 由 env 在默认 PATH 解析，两条约束兼顾。server unit 走 helper，不变 |

- **协作纪律**：3 个实现 worker 曾就版本门禁直连形成「本期不做」共识，但绕过主理人
  中转导致漏掉裁决 26 / 27 两处缺陷。已明确要求后续跨 worker 契约结论必须经主理人
  中转并经独立核验后方可采信。
- **同步落盘**：`decisions.md`（裁决表新增 25~27、§3 构建行改 `dist/server.mjs`、
  §5 风险表版本错配行改写、§4 作废清单新增变更 12 行）、`delivery-plan.md`
  （§3.8 `ExecStart` 改 `/usr/bin/env node`、§4 裁决表补 25~27、§7 风险表版本错配行）、
  根 `README.md` / `README.zh-CN.md`（状态段由「暂停」改「Phase 3 进行中」）、
  产品 README（状态段 + 变更 14 摘要）、本文件、工作记忆。
- **当前**：`impl-packaging` 收尾中，`impl-server` 落实裁决 26 中；两者回报后进入
  Phase 4 静态一致性审查。本机仍无法实跑构建 / 测试，CI 为唯一实际验证入口。

## 变更 15：Phase 4 静态一致性审查通过（2026-11-27）

`impl-packaging` 的三处修正已全部落盘，并经主理人**独立静态核验**（不采信 worker
自检，延续变更 14 的协作纪律）。Phase 3 三个实现 worker 的落盘内容全部闭合：

| 核验项 | 结论 |
|---|---|
| 裁决 27 / client unit | `packaging/client/systemd/cotfea-client.service:17` 为 `ExecStart=/usr/bin/env node /usr/lib/cotfea-client/serve.mjs`，注释同步裁决；server unit 仍走 `/usr/bin/cotfea-service run` |
| 裁决 25 / CI 版本门禁 | `.github/workflows/ci.yml:315-326` 的 `X-Cotfea-Client-Version` / `GATE_OK` / 版本错配 exit 断言已替换为纯字段探测（`apiVersion` + `minClientVersion` 存在性），并注释「本期不做版本门禁」；全仓 Grep 确认实现文件里这些 token 零残留 |
| ci.yml:302 | 已改 `/usr/bin/env node ...`，不再硬编码 `/usr/bin/node`；与裁决 27 全仓口径一致 |
| 裁决 26 / 软件版本 | 全仓 `3.1.0` 在代码与配置里零残留（`^8.3.1` 为依赖版本）；`SERVER_VERSION` / `MIN_CLIENT_VERSION` = `0.1.0`，`API_VERSION='v1'`；`/meta` 返回 `serverVersion` / `apiVersion` / `minClientVersion` |
| install.sh | 含 Node>=18 外部环境前提（Debian 12 / Ubuntu 22.04 特别提示）与「先本机 setup 再反代」两项，setup 抢跑风险已显式写出 |
| release.yml | 双架构 matrix（amd64 / arm64）+ 4 .deb + 4 .tar.gz + SHA256SUMS 汇总 + `gh release create` |
| Taskfile.yml | `verify` 的 6 条加固断言在两个 unit 上均成立（client unit 也带 `User=cotfea` / `ProtectSystem=strict` 等）；`scripts/build.mjs` 支持 `--skip-install` / `--skip-build` / `--arch` / `--node-abis`，与 Taskfile / CI 参数闭合 |
| terminal 产物链路 | `manifest.entry=/apps/terminal/index.js` → `build.mjs` 把 `apps/terminal/dist` 汇入 `/usr/share/cotfea-client/apps/terminal/` → `serve.mjs` 静态根 `COTFEA_CLIENT_ROOT` → server `TERMINAL_WS_PATH=/api/terminal/v1/ws`（`meta.wsPath` 回显）→ `test/auth.test.mjs` 断言路径不含 `?`，全链一致 |
| CI 冒烟 8 步 | 安装策略 / 3 个 ABI 变体 / 按 unit 启动 / 回环绑定 / 版本字段 / WS 首帧鉴权 / `process.versions.modules` 加载 `.node` / purge 保留数据目录，无版本门禁残留 |

- **一处可接受偏差（记录，不改）**：CI 第 5 步当前只断言 `apiVersion` /
  `minClientVersion` 字段存在，未断言 `serverVersion === "0.1.0"` 字面值。这是
  为避免把软件版本硬编码进 CI（升级版本需同步改 CI）；裁决 26 已通过源码 Grep
  核验、AC-1 的「版本字段存在」也已覆盖，**不补断言、不引入未实跑改动**。
- **同步落盘**：本文件、产品 README（状态段 + 变更 15 摘要）、根 `README.md` /
  `README.zh-CN.md`（Status 段）、工作记忆。
- **结论收窄（见变更 16）**：本节「Phase 4 静态审查通过」只覆盖裁决 25~27
  与跨文件契约，**不含依赖安装入口**。随后的 Phase 4 复审发现全仓缺
  `pnpm-lock.yaml` 却处处 `--frozen-lockfile`，CI 首步必挂，已按裁决 28 修复。
- **当时状态**：Phase 3 落盘完成、该轮静态审查通过。本机仍无法启动外部进程，
  **CI 是唯一实际验证入口**；首次 CI 实跑结果与首版 release 版本号仍列「待登记」。

## 变更 16：Phase 4 复审发现并修复 CI 首步阻断（裁决 28）

主理人在同步变更 15 后继续深挖安装链路，发现一个**比版本门禁更靠前**的阻断项：
它不在冒烟阶段，而在 CI 的**第一个实际步骤**就失败。

- **事实核验**：
  - `Glob **/pnpm-lock.yaml` → 全仓**无锁文件**；`.gitignore` 未忽略锁文件（非误删）。
  - `ci.yml` 安装步骤原为 `pnpm install --frozen-lockfile`（`static-and-build` job
    第一个实际动作）；`release.yml:154` 调 `build.mjs` 未带 `--skip-install`，
    `build.mjs:334` 同样 frozen install；`Taskfile.yml install` 第三入口同样。
  - `build.mjs:326` 自己已留「仓库缺 `pnpm-lock.yaml`；frozen install 将失败」的
    **警告但未处理** —— 属于已知未闭合隐患。
  - pnpm 在 CI 环境下默认冻结，缺锁文件必报 `ERR_PNPM_NO_LOCKFILE`；因此
    `pnpm -r lint / typecheck / build`、8 步冒烟、release 打包**全部不可达**。
  - 三工程 `build` / `typecheck` 脚本齐全（无 `lint`，`ci.yml` 已条件跳过），
    版本统一 `0.1.0`；排除「脚本缺失」这一干扰解释。
- **裁决 28：骨架期条件式安装**，不伪造、不放宽、不改需求：
  - 三处入口统一改为「有 `pnpm-lock.yaml` → `--frozen-lockfile`；无 →
    `--no-frozen-lockfile` 生成并 `echo` 提示提交回仓库」。
  - **不手写 / 不伪造锁文件**：本机无法启动外部进程且 pnpm 未安装，伪造的
    `pnpm-lock.yaml` 会破坏依赖树与 integrity 校验，比缺失更危险。
  - **不放弃冻结语义**：首次 Linux / CI 构建生成并提交锁文件后，三处自动回到
    可复现的 `--frozen-lockfile`，无需再改代码。
- **同步落盘**：`.github/workflows/ci.yml`（安装步骤 + 第 2 个 `build.mjs`
  入口由脚本内部条件式覆盖）、`scripts/build.mjs`（`main()` 条件分支 + 文件头
  流程注释）、`Taskfile.yml install`、根 `README.md` / `README.zh-CN.md`
  （Linux 验证步骤）、`delivery-plan.md`（§3.8 / §4 裁决表 / §6）、
  `decisions.md`（裁决 28）、产品 README（状态段 + 变更 16 摘要）、本文件、
  工作记忆。
- **当前**：三处执行入口与 `release.yml` → `build.mjs` 链路均已闭合。本机仍无法
  实跑，**CI 是唯一实际验证入口**；首次 CI 实跑结果、首版 release 版本号、
  **首次生成的 `pnpm-lock.yaml` 提交回仓库**仍列「待登记」。

## 变更 17：Phase 4 独立复核通过 + pnpm 10 构建脚本白名单（裁决 29）

- **独立只读复核**：新起 `verify-phase4` worker（不复用实现 worker 的上下文），
  从 CI 第一个实际步骤顺链核查，仅用 Read / Grep / Glob、未改文件、未启进程。
  结论：A 未发现阻断 / 缺陷，B 无修正建议，C **裁决 28 静态层面闭合**、
  **没有比它更靠前的 CI 首步阻断**。具体判定：
  - `static-and-build`：`corepack enable` + `pnpm -v` 依 `packageManager:
    pnpm@10.0.0` 下载，CI 非交互、Node≥18.12 可完成，不必然失败；
    `grep -qs` 的 lint 探测在 `set -euo pipefail` 下正确走跳过分支；
    `pnpm -r` 默认不含 workspace root，不会自递归根 `package.json` 的
    `pnpm -r build`。
  - `pty` job 用独立 `.ci-pty` 目录 + npm 编译 `node-pty`，npm 不识别
    `pnpm-workspace.yaml`，不受锁文件缺失 / 冻结影响。
  - `ci.yml` 第 2 个 `build.mjs`（package job）与 `release.yml` 的两处调用
    均未带 `--skip-install`，由 `build.mjs` 内部条件式覆盖；无第 4 个裸
    `--frozen-lockfile` 执行点。
  - YAML 块标量 / heredoc（`<<'SMOKE'`）/ `set -eu` 与 `build.mjs` 分支顺序
    静态均正确；裁决 25 / 26 / 27 仍成立；文档与代码一致。
- **复核保留口径 → 裁决 29 显式固化**：复核员把「pnpm 10 对依赖 build scripts
  的放行行为」列为须 CI 实跑为准。主理人核查后不把它当阻断、也不含糊留白：
  - 已核实 pnpm 10 默认拦截依赖 `postinstall`（警告级，非硬失败；硬错误是
    pnpm 11 的 `strictDepBuilds`）；esbuild 二进制来自 `@esbuild/*`
    optionalDependencies，但社区有 `Cannot find module @esbuild/linux-x64`
    实例，显式放行更稳。
  - **根 `package.json` 加 `"pnpm": { "onlyBuiltDependencies": ["esbuild"] }`**：
    只放行 esbuild（Vite / server 打包都要它）；**绝不放行 node-pty** —— 按
    裁决 23 目标机不编译、CI 独立预编译 6 份 `.node`，`apps/server/build.mjs`
    已把 `pty.node` 的 require 重写为运行时 ABI 惰性加载，workspace 安装期
    无需编译；若误放行（如 `pnpm approve-builds --all`），会在未装
    `build-essential` / `python3` 的 `static-and-build` job 触发 node-gyp 失败。
  - 配置位置为 pnpm 10 的根 `package.json` `pnpm` 字段；新版 pnpm 改用
    `pnpm-workspace.yaml` 的 `allowBuilds` / `strictDepBuilds`，升级时需迁移。
- **同步落盘**：根 `package.json`、`decisions.md`（裁决 29）、本文件
  （变更 17）、`delivery-plan.md`（§3.8 构建流程注记 + §4 裁决表）、
  产品 README（变更 17 摘要）、工作记忆。
- **当前**：Phase 4 静态审查经独立复核收口。本机仍无法实跑，**CI 是唯一实际
  验证入口**；build scripts 实际放行行为仍以首次 CI 实跑为准。

## 2026-11-28 · 技术栈升级：Fastify 4 → Hono，Vite 6 → Vite 8

- 服务端 HTTP 框架由 **Fastify 4**（`fastify` + `@fastify/websocket`）换为 **Hono on Node**：
  `hono` + `@hono/node-server` 1.x + `@hono/node-ws`（底层 `ws`）。不使用
  `@hono/node-server` 2.x，因为该大版本要求 Node ≥ 20，与冻结约束
  「Node 外部环境、`Depends: nodejs (>= 18)`、不锁 22」冲突；1.x 仍支持
  Node 18.14.1+（Debian 12 的 18.19.0 满足）。
- WebSocket 仍是 `/api/terminal/v1/ws`、首帧认证、token 不进 URL、ping/pong、
  关连即杀进程组。CORS 在 Upgrade 握手路径上不改响应头，避免与
  `upgradeWebSocket` 的 header 冲突；Origin 白名单仍在升级前以 403 拒绝。
- 前端工具链由 **Vite 6** 升到官方 **Vite 8**（Rolldown + Oxc）及配套
  `@vitejs/plugin-vue` 6。client 与 terminal 都走这条工具链，不引入 Rsbuild。
  terminal 仍构建为单个自包含 `dist/index.js`，由 client 运行时动态加载。
- esbuild 仍把 server 打成单个 `dist/server.mjs`（及 `dist/index.mjs` 别名）。
  冻结决策未改：两个 deb、JSON 账号库、`cotfea` 用户、窗口系统、node-pty
  ABI 矩阵、Ubuntu 24.04 ABI 109 安装说明。
- 同步：`decisions.md` §3、`requirements.md` 默认项 4、根 README 双语技术栈表、
  `apps/server` 双语 README、`delivery-plan.md` §3.6。

## 2026-11-28 · 在线安装脚本

- 根目录 `install.sh` 增加与 mingle-cli 同类的 `curl | sh` 在线安装：识别
  amd64/arm64，读取 `AgentsRepos/CotfeaOS` 最新稳定 GitHub Release，只走 HTTPS，
  对照 `SHA256SUMS` 校验后安装本架构的 `cotfea-server` 与 `cotfea-client`。
- 有 `dpkg` 时安装两个 `.deb`。没有 `dpkg` 时才把两个 tar.gz 解到系统根。
  压缩包是包目录树，不是可搬迁前缀，因此**不做** `~/.local` 安装；Node 仍是
  外部环境（`>= 18`），不打包。两条路径都**不** enable / start，并保留
  「先本机 setup、再反代」的说明（裁决 21）。
- 本地目录（显式路径，或无参数且 `./dist` 存在）不访问 GitHub，供本地构建和
  CI 使用；目录内必须有 `SHA256SUMS`。尚无 Release 时在线路径明确失败，
  提示本地构建，不创建 tag / Release。
- `scripts/build.mjs` 打 tar.gz 时加上 `--owner=0 --group=0`，避免 tarball
  记下 CI runner 的 uid。`release.yml` 的说明补上在线安装命令。
- 根 README 双语里过时的「尚未提交锁文件 / LICENSE 将补 / 本机不能跑构建」
  已改成与仓库一致的安装和发布说明。冻结的需求基线（两个 deb、Node 外部环境、
  不自动启动服务、裁决 21）没有改。
- **仍未发布 GitHub Release，也没有打 `v*` tag。**

## 2026-12-01 · install.sh 可只装 server 或只装 client

- `install.sh` 增加包选择器：`server` / `client`（等同 `--server` / `--client`）。
  不写，或两个都写，仍安装或下载两个包。在线、`--local`、`--download`、`--arch`
  都生效。只校验并下载被选中的文件；另一个包可以不存在。两包版本必须一致的检查
  只在同时安装时做。
- `server` / `client` 单独出现时不是目录名。目录确实叫这个名字时仍用
  `--local server` / `--local client`。
- 安装后的说明按实际安装的包来写：server 只听 `127.0.0.1:8081`，client 默认听
  `0.0.0.0:8080`。仍要求 Node.js >= 18，仍不 enable / start systemd。
- 冻结决策未改：两个独立 deb、Node 外部环境、裁决 21 的 setup 顺序、不自动启动。
  根 README 双语、`delivery-plan.md` §3.8 与 `scripts/test-install.sh` 已同步。
- 本次改动不创建 tag，也不发布 GitHub Release。在线安装仍然只读取已有的稳定 Release；
  如果当时没有稳定 Release，命令会失败并提示本地构建。

## 2026-12-02 · 变更 18：systemd 用户服务（纠正 `User=cotfea`）

- 用户纠正「非 root 就可以」。原先落地成系统 unit 的 `User=cotfea` 并创建专用系统账号。
  现改为 systemd 用户服务：谁执行 `systemctl --user`，进程和终端 shell 就是谁，并且不是 root。
  不是「谁执行安装脚本，就用谁的身份跑」。
- unit 移到 `/usr/lib/systemd/user/`，去掉 `User=` / `Group=`，不再创建 `cotfea` 账号。
  配置默认 `~/.config/cotfea/config.json`，数据默认 `~/.local/state/cotfea`
  （尊重 `XDG_CONFIG_HOME` / `XDG_STATE_HOME`，以及 systemd 的
  `ConfigurationDirectory=` / `StateDirectory=`）。
- `cotfea-service` 的 start/stop/restart/status/daemon-reload 改为 `systemctl --user`，并拒绝 root。
  client 用 `/usr/bin/cotfea-client` 启动。uid 0 退出 78。
- 安装说明写明 `loginctl enable-linger`。安装脚本和 postinst 不替用户开启 linger，
  也不自动 enable / start。
- 监听不变：server `127.0.0.1:8081`，client 默认 `0.0.0.0:8080`。
- 裁决 30。同步 requirements、acceptance、decisions、delivery-plan、user-stories、
  产品 README、根 README 双语与组件 README。

## 2026-12-02 · 变更 19：安装不依赖 Node.js

- `install.sh` 不再调用 `node` 解析 GitHub Release JSON（改为 awk），安装前也不再
  `require_node`。找不到 Node 不会让安装失败。
- 两个 deb 去掉 `Depends: nodejs (>= 18)`。没有系统 nodejs 包时 `dpkg -i` 仍然成功。
- Node >= 18 仍是运行时外部依赖，不打包、不锁 22。由执行 `systemctl --user` 的那个用户
  提供。启动脚本查找 PATH，以及 nvm、fnm、volta、asdf、nodenv、n 的常见路径，不用 root 的 PATH。
- 裁决 31，收窄方案 A 的安装依赖，不改变「Node 是外部环境」本身。
- 同步测试、CI 冒烟、Taskfile、README 与产品文档。本次不打 tag，不发布 GitHub Release。

## 2026-12-02 · 变更 20：一个 cotfea-service 管两个服务

- `cotfea-service` 同时管理 `server` 和 `client`，不再只有 server 的系统级操作，也不再另设一套 client 管理命令。
- `start` / `stop` / `restart` / `status` / `enable` / `disable` / `run` / `env` 必须带且只带一个服务名，例如 `cotfea-service enable --now server`、`cotfea-service start client`。省略服务名或一次写两个名字都会报错，不会默认操作两个。
- `enable` 和 `disable` 可以加 `--now`，仍然只动那一个服务。
- `daemon-reload` 重载当前用户的 systemd manager，不带服务名。
- 仍然拒绝 root，只走 `systemctl --user`，不执行 `loginctl enable-linger`。安装脚本不自动 enable / start，说明里也改成两条分开的命令。
- client 包自带同一份脚本。只装 client 时，若 `/usr/bin/cotfea-service` 还不存在，postinst 把它链接到 client 包里的副本。server 包仍然拥有 `/usr/bin/cotfea-service`。
- unit：server `ExecStart=/usr/bin/cotfea-service run server`；client `ExecStart=/usr/lib/cotfea-client/cotfea-service run client`。不再有 `/usr/bin/cotfea-client`。

## 2026-12-02 · 软件版本 0.2.0

- 全仓当前软件版本从 `0.1.0` 升到 `0.2.0`。不用 `0.1.1`，是因为变更 18～20 相对 `0.1.0` 已经是破坏性变更：systemd 用户服务、安装不再依赖 Node、配置/数据路径与运行身份都变了。
- 根 `package.json`、client / server / terminal 的 `package.json`、terminal `manifest.json`、`SERVER_VERSION` 与 `MIN_CLIENT_VERSION` 同步为 `0.2.0`。deb 的 `Version` 仍由 `scripts/build.mjs` 从根 `package.json` 注入，不另写死。
- `API_VERSION` 仍是 `v1`。版本字段仍只返回，不做门禁（裁决 25）。Node 仍是运行时外部依赖 >= 18，不打进 deb，不锁 22。账号库仍是纯 JSON。server 默认仍是 `127.0.0.1`。安装脚本仍不自动 enable / start。两包仍可独立安装。
- `.github/workflows/release.yml` 生成的说明写明相对 `0.1.0` 不能原样升级，包括不会自动搬走 `/var/lib/cotfea` 里的旧账号库。
- 本次只同步版本号与发版说明。不打 tag，不发布 GitHub Release。标签 `v0.2.0` 在本变更合进 main 之后由人工推送，已有的 `release.yml` 在 `v*` 标签上发布 4 个 deb、4 个 tarball 和 `SHA256SUMS`。
- 裁决 26 的历史记录仍写当时统一到 `0.1.0`，不改写成 `0.2.0`。`scripts/test-install.sh` 里的 `0.1.0` 是伪造 Release 的文件名，不读取包版本，因此不动。

## 2026-12-03 · 变更 21：启动时自己找到 mise 的 Node

- `systemctl --user` 不加载交互 shell 的 PATH。mise 的 Node 在
  `~/.local/share/mise/installs/node/<版本>/bin/node`（`latest` 链到当前版本），
  不在 systemd 用户会话的默认 PATH 上。原先的解析器只搜 nvm、fnm、volta、asdf、
  nodenv、n 和当前 PATH，所以 mise 用户的 `cotfea-server.service` /
  `cotfea-client.service` 会在几十毫秒内以退出码 78 失败。
- `packaging/resolve-node.sh` 按现有版本管理器的方式补上 mise：尊重
  `MISE_DATA_DIR`、`XDG_DATA_HOME`，默认 `~/.local/share/mise`；安装根可用
  `MISE_INSTALLS_DIR`。优先可用的 `installs/node/latest/bin/node`，否则在已安装
  版本里取 >= 18 的最新一个。不调用 `mise`，也不使用 `shims/node`。
- 顺序不变：`COTFEA_NODE` 仍优先，设了但不可用时不回退；nvm / fnm / volta /
  asdf / nodenv / n 的默认版本仍排在 mise 之前；用户自己的安装仍优先于 PATH
  上的系统 Node。不 source 用户的登录 shell，不改变服务运行身份。
- 裁决 32。同步 requirements、decisions、delivery-plan、产品 README、根 README
  双语、server README 双语、`install.sh` 说明与发版说明里的版本管理器列表。
- 软件版本保持 `0.2.0`。`API_VERSION` 仍是 `v1`。本次不打 tag，不发布 GitHub Release。

## 2026-12-03 · 变更 22：`cotfea-service update`

- 增加 `cotfea-service update server` 与 `cotfea-service update client`。一条命令只更新被点名的那一个包，不再把 `curl | sudo sh` 当成唯一升级方式。
- `install.sh --print-latest` 只打印最新稳定 GitHub Release 的 tag，不安装、不要求 root、也不读取本地 `./dist`。更新用这个 tag 和该包的 `dpkg-query` 版本比较：相同则不重装不重启；本地更新则不降级；更旧才执行 `install.sh --online <server|client>`，并校验该 Release 的 `SHA256SUMS`。
- 安装仍写 `/usr`，没有家目录前缀。日常命令继续拒绝 root（退出码 78）。`update` 在普通用户下自己请求 sudo 跑 `install.sh`，并事先说明会要密码；没有 sudo 或 sudo 失败就停止。若 `update` 自己是 root，安装后不调用 `systemctl --user`。普通用户安装成功后只 `daemon-reload` 并 restart 那一个服务，不 enable，不 enable-linger。
- 读不到 `dpkg-query` 或版本无法比较时不猜测。不把 Node 引入安装或更新。软件版本保持 `0.2.0`，`API_VERSION` 仍是 `v1`。本次不打 tag，不发布 GitHub Release。
- 裁决 33。同步 requirements、decisions、acceptance、user-stories、delivery-plan、产品 README、根 README 双语与发版说明。

## 2026-12-10 · 软件版本 0.2.1

- 全仓当前软件版本从 `0.2.0` 升到 `0.2.1`。`v0.1.0` 与 `v0.2.0` 均已发布，`0.2.1` 不复用已有标签。相对 `0.2.0` 是修复与新增功能，不是破坏性变更。
- PR #7 让 `cotfea-service` 自动发现 mise 安装的 Node：按真实二进制查找，尊重 `MISE_DATA_DIR` / `XDG_DATA_HOME` / `MISE_INSTALLS_DIR`，优先可用的 `node/latest`（>= 18），不使用 `shims/node`，`COTFEA_NODE` 仍最高优先。
- PR #7 新增 `cotfea-service update server` 与 `cotfea-service update client`：一次只更新被点名的一个包，版本相同不重装不重启，本地版本更新不降级，更旧才在线安装并校验 `SHA256SUMS`。
- 根 `package.json`、client / server / terminal 的 `package.json`、terminal `manifest.json`、`SERVER_VERSION` 与 `MIN_CLIENT_VERSION`、auth 测试断言、双语文 README、server 双语文 README、产品 README 以及发版说明同步为 `0.2.1`。deb 的 `Version` 仍由 `scripts/build.mjs` 从根 `package.json` 注入。
- `API_VERSION` 仍是 `v1`，版本字段仍只返回、不做兼容门禁。账号库、默认监听地址、每用户配置与数据路径、两包独立安装均不变。
- 本次不打 tag，不创建 GitHub Release；`v0.2.1` 待本变更合进 main 后由人工推送。
- 裁决 26 与变更 21/22 的历史记录保留当时版本。`scripts/test-install.sh` 的 `0.1.0` / `0.2.0` 是伪造 Release 文件名与版本比较夹具，`scripts/test-resolve-node.sh` 中的版本是 `update` 逻辑夹具，均不随包版本改写。

## 2026-12-10 · 软件版本 0.2.2

- 全仓当前软件版本从 `0.2.1` 升到 `0.2.2`。`v0.2.1` 已发布，`0.2.2` 不复用已有标签。相对 `0.2.1` 是功能增强，不是破坏性变更。
- PR #9 为 Node 26 / ABI 147 增加 `node-pty` 预编译：每个架构的 `cotfea-server` deb 内含 Node 18/20/22/26 四份 `.node`，运行时按 `process.versions.modules` 选目录加载；终端可以在 Node 26 上打开，目标机无需编译 `node-pty`。
- 根 `package.json`、client / server / terminal 的 `package.json`、terminal `manifest.json`、`SERVER_VERSION` 与 `MIN_CLIENT_VERSION`、auth 测试断言、双语文 README、server 双语文 README、产品 README 以及发版说明同步为 `0.2.2`。deb 的 `Version` 仍由 `scripts/build.mjs` 从根 `package.json` 注入。
- `.github/workflows/release.yml` 的 Release 正文模板改为相对 `0.2.1` 的非破坏性更新，写明 Node 26 / ABI 147 的 `node-pty` 预编译和 Node 26 上的终端支持。
- `API_VERSION` 仍是 `v1`，版本字段仍只返回、不做兼容门禁。账号库、默认监听地址、每用户配置与数据路径、两包独立安装均不变。
- 本次不打 tag，不创建 GitHub Release；`v0.2.2` 待本变更合进 main 后由人工推送。
- 裁决 26 与变更 21/22 的历史记录保留当时版本。`scripts/test-install.sh` 的 `0.1.0` / `0.2.0` 是伪造 Release 文件名与版本比较夹具，`scripts/test-resolve-node.sh` 中的版本是 `update` 逻辑夹具，均不随包版本改写。

## 2026-12-10 · 软件版本 0.2.3

- 全仓当前软件版本从 `0.2.2` 升到 `0.2.3`。`v0.2.2` 已发布，`0.2.3` 不复用已有标签。相对 `0.2.2` 是非破坏性更新。
- PR #11 为 `install.sh` 与 `cotfea-service update` 增加可选 `--github-prefix PREFIX`（也接受 `--github-prefix=PREFIX`）和环境变量 `COTFEA_GITHUB_PROXY`，命令行参数优先。指定前缀后把 GitHub HTTPS 地址从 `https://HOST/...` 改写成 `https://PREFIX/HOST/...`；不指定则地址不变。`--proxy` 名称未使用，保留给以后。
- 前缀覆盖 `api.github.com` 的最新版本查询、Release 资产（`SHA256SUMS` 与 `.deb` / `.tar.gz` 安装包），以及 `cotfea-service update` 下载 `raw.githubusercontent.com` 上的 `install.sh`。`install.sh server|client` 与 `cotfea-service update server|client` 仍只处理被点名的一个组件；`--local` 不访问 GitHub。
- 根 `package.json`、client / server / terminal 的 `package.json`、terminal `manifest.json`、`SERVER_VERSION` 与 `MIN_CLIENT_VERSION`、auth 测试断言、双语文 README、server 双语文 README、产品 README 以及发版说明同步为 `0.2.3`。deb 的 `Version` 仍由 `scripts/build.mjs` 从根 `package.json` 注入。
- `.github/workflows/release.yml` 的 Release 正文模板改为相对 `0.2.2` 的非破坏性更新，写明 GitHub 代理前缀及两种参数形式、环境变量优先级和覆盖范围。Node 26 / ABI 147 预编译作为既有能力保留。
- `API_VERSION` 仍是 `v1`，版本字段仍只返回、不做兼容门禁。账号库、默认监听地址、每用户配置与数据路径、两包独立安装均不变。
- 本次不打 tag，不创建 GitHub Release；`v0.2.3` 待本变更合进 main 后由人工推送。
- 裁决 26 与变更 21/22 的历史记录保留当时版本。`scripts/test-install.sh` 的 `0.1.0` / `0.2.0` 是伪造 Release 文件名与版本比较夹具，`scripts/test-resolve-node.sh` 中的版本是 `update` 逻辑夹具，均不随包版本改写。

## 2026-12-10 · 软件版本 0.2.4

- 全仓当前软件版本从 `0.2.3` 升到 `0.2.4`。`v0.2.3` 已发布，`0.2.4` 不复用已有标签。相对 `0.2.3` 是非破坏性更新。
- PR #13 修复发布包里终端打不开的问题。v0.2.3 的 `cotfea-server` 包中，`node-pty` 1.1.0 通过动态 require 查找 `prebuilds/linux-x64/pty.node`，找不到随包安装在 `/usr/lib/cotfea-server/pty/<abi>-linux-<arch>/pty.node` 的预编译模块，打开终端时报 `Failed to load native module: pty.node, checked: build/Release, build/Debug, prebuilds/linux-x64`。
- 打包后的 `server.mjs` 现在走 `node-pty` 自身的加载入口，按 `process.versions.modules` 选 ABI 目录加载预编译模块；Debian 的 `amd64` 目录优先，Node 风格的 `x64` 目录作为后备。支持的 ABI 仍是 108/115/127/147（Node 18/20/22/26）。ESM banner 补上 `__dirname`，供 Unix 终端计算路径；Linux 上使用 `forkpty`，不执行 `spawn-helper`。
- 根 `package.json`、client / server / terminal 的 `package.json`、terminal `manifest.json`、`SERVER_VERSION` 与 `MIN_CLIENT_VERSION`、auth 测试断言、双语文 README、server 双语文 README、产品 README 以及发版说明同步为 `0.2.4`。deb 的 `Version` 仍由 `scripts/build.mjs` 从根 `package.json` 注入。
- `.github/workflows/release.yml` 的 Release 正文模板改为相对 `0.2.3` 的非破坏性更新，以终端原生模块加载修复为本次主要内容；`--github-prefix` / `COTFEA_GITHUB_PROXY` 和原安装示例继续保留为仍有效的能力与用法。
- `API_VERSION` 仍是 `v1`，版本字段仍只返回、不做兼容门禁。账号库、配置和数据路径、默认监听地址、两包独立安装与既有管理命令均不变。
- 本次不打 tag，不创建 GitHub Release；`v0.2.4` 待本变更合进 main 并由 CI 确认后人工推送。
- 裁决 26 与变更 21/22 的历史记录保留当时版本。`scripts/test-install.sh` 的 `0.1.0` / `0.2.0` 是伪造 Release 文件名与版本比较夹具，`scripts/test-resolve-node.sh` 中的版本是 `update` 逻辑夹具，均不随包版本改写。

## 2026-12-10 · 软件版本 0.2.5

- 全仓当前软件版本从 `0.2.4` 升到 `0.2.5`。`v0.2.4` 已发布，`0.2.5` 不复用已有标签。相对 `0.2.4` 是非破坏性更新。
- PR #15 统一项目定位为面向 Linux 的开源 Web 桌面，保留装在自建家庭服务器上、通过浏览器管理的说明。
- PR #15 删除 README、NOTICE、产品文档和安装包描述中点名第三方产品的内容及不隶属声明；发布说明同步清理，避免继续出现这类描述。
- 根 `package.json`、client / server / terminal 的 `package.json`、terminal `manifest.json`、`SERVER_VERSION` 与 `MIN_CLIENT_VERSION`、auth 测试断言、双语文 README、server 双语文 README、产品 README 以及发版说明同步为 `0.2.5`。deb 的 `Version` 仍由 `scripts/build.mjs` 从根 `package.json` 注入。
- `.github/workflows/release.yml` 的 Release 正文模板改为相对 `0.2.4` 的非破坏性更新；标题为「相对 0.2.4 的更新」，以描述清理为本次主要内容。`--github-prefix` / `COTFEA_GITHUB_PROXY` 与安装示例继续保留为仍有效的能力与用法；`0.2.4` 的终端原生模块加载修复不再作为本版主要内容。
- `API_VERSION` 仍是 `v1`，版本字段仍只返回、不做兼容门禁。账号库、配置和数据路径、默认监听地址、两包独立安装与既有管理命令均不变。
- 本次不打 tag，不创建 GitHub Release；`v0.2.5` 待本变更合进 main 并由 CI 确认后人工推送。
- 裁决 26 与变更 21/22 的历史记录保留当时版本。`scripts/test-install.sh` 的 `0.1.0` / `0.2.0` 是伪造 Release 文件名与版本比较夹具，`scripts/test-resolve-node.sh` 中的版本是 `update` 逻辑夹具，均不随包版本改写。

## 待登记（随交付方案与实现补齐）

- 架构侧对开箱即用机制的选型结果、`node-pty` N-API / ABI 核实结论与编译矩阵。
- `serverId` 生成规则、`apiVersion` 兼容跨度、`init.lock` 与纯 JSON 账号库落地细节、
  CSP 粒度、终端判定命令集最终取值。
- 是否单列 `docs/architecture/`（产品文档语言已定稿，见变更 6）。
- 资源目标实测（arm64 板）。两包共写 `/etc/cotfea/` 已由变更 18 取消：配置和数据按启动用户分开。
- 基线 v3.1 的 CI 验证结果。首版软件版本已定为 `0.2.0`（见上文「软件版本 0.2.0」）；标签 `v0.1.0`、`v0.2.0`、`v0.2.1`、`v0.2.2`、`v0.2.3` 与 `v0.2.4` 均已发布。
- ~~首次 Linux / CI 构建生成的 `pnpm-lock.yaml` 提交回仓库~~ **已完成**：
  `pnpm-lock.yaml` 已在仓库中，三处安装入口走 `--frozen-lockfile`。裁决 28 的
  无锁文件分支仍留在脚本里。
- **升级 pnpm 大版本时迁移构建脚本白名单**：当前 `onlyBuiltDependencies` 在根
  `package.json` 的 `pnpm` 字段（pnpm 10 语法）；新版 pnpm 用
  `pnpm-workspace.yaml` 的 `allowBuilds` / `strictDepBuilds`，硬错误语义也不同
  （裁决 29）。
