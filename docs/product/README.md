# CotfeaOS 产品文档

CotfeaOS 是面向自建 NAS / 家庭服务器 Linux 用户的开源 Web 桌面 / NAS 管理框架，
形态参照飞牛 fnOS，本期只交付最简框架。本目录是**产品文档**，与代码同仓、同步维护。

**当前目录即工程目录**：工程根目录为仓库根，`docs/product/` 直接位于根下，
不额外套一层项目名目录。

## 文档语言约定（2026-11-27 确认）

| 层级 | 位置 | 约定 |
|---|---|---|
| **产品文档** | `docs/product/`（本目录） | **统一中文**，不做双语切换。本文件即中文主索引，本目录不再另设 `README.zh-CN.md` |
| **项目根文档** | 仓库根 `README.md` / `README.zh-CN.md` | **英文默认、可切换中文**：`README.md` 为英文默认，`README.zh-CN.md` 为中文，顶部放 `English · 简体中文` 切换，参照 `AgentsRepos/mingle-cli` 形式 |

两层不混用：产品文档目录不出现 `English · 简体中文` 切换，根文档的英文默认也不约束 `docs/product/`。
根文档已创建：仓库根 `README.md`（英文默认）与 `README.zh-CN.md`（中文，顶部切换），
描述项目说明、本期范围、技术栈、仓库结构、安全须知与 Linux 验证步骤。

> **状态：基线 v3.1 — 已定稿（2026-11-27），并含变更 12 窗口范围纠正。**
> Phase 1 两位成员 v3 定稿均已回传、Phase 2《[项目交付方案](delivery-plan.md)》
> 已合成；**Phase 3 实现已落盘完成**（三个独立工程 `apps/{server,client,terminal}`、
> packaging / scripts / CI / `install.sh` / `Taskfile.yml` 均已写入），
> **Phase 4 静态一致性审查通过**（裁决 25~27 修正全部核验、跨文件契约闭合；
> 复审另发现并修复 1 处 CI 首步阻断，见变更 16 / 裁决 28）。
> `pnpm-lock.yaml`、`LICENSE`、`NOTICE` 已在仓库中。在线 `install.sh` 只读取已有的
> 稳定 GitHub Release，不会自己打 tag 或发布。如果当时没有稳定 Release，它会明确失败
> 并提示本地构建。CI 仍是构建、冒烟和安装脚本检查的验证入口。
>
> **当前软件版本是 `0.2.4`。** 相对 `0.2.3` 为非破坏性更新：PR #13 修复发布包里 `node-pty` 原生模块的加载路径，打包后的 `server.mjs` 按当前 Node ABI 从 `/usr/lib/cotfea-server/pty/<abi>-linux-<arch>/pty.node` 加载预编译模块，Debian `amd64` 目录优先、`x64` 目录后备，并为 ESM 产物补齐 `__dirname`。相对 `0.1.0` 的 `0.2.0` 破坏性变更仍见 [changelog.md](changelog.md)。`API_VERSION` 仍是 `v1`。`3.1` 仍是需求基线号，不是软件版本。
>
> **变更 14 / 裁决 25~27**：本期不做版本门禁（版本字段仅作架构预留）；
> 全仓软件版本统一 `0.1.0`（`3.1` 是需求基线号）；client unit 用
> `ExecStart=/usr/bin/env node ...`。见 [decisions.md](decisions.md)。
>
> **变更 15**：Phase 4 静态审查通过；CI 第 5 步版本字段探测未硬编码 `0.1.0`
> 字面值（可接受偏差，避免升级版本时同步改 CI）。见 [changelog.md](changelog.md)。
>
> **变更 16 / 裁决 28**：复审发现全仓缺 `pnpm-lock.yaml` 而三处安装入口均写死
> `--frozen-lockfile`，CI 首步必挂。已改「有锁文件冻结 / 骨架期无锁文件生成」的
> 条件式安装，**不伪造锁文件、不放弃冻结语义**；生成并提交锁文件后自动恢复。
> 见 [changelog.md](changelog.md)、[decisions.md](decisions.md)。
>
> **变更 17 / 裁决 29**：独立只读复核员顺链核查，确认裁决 28 闭合、无更靠前
> 阻断；另把 pnpm 10 构建脚本白名单显式固化为「只放行 esbuild、绝不放行
> node-pty」（防御性配置，非阻断）。见 [changelog.md](changelog.md)。
>
> **变更 8 / 9**：动手前 7 条决策已定稿；遗留 2 项按推荐关闭 ——
> **方案 A**（Node 作外部环境、deb 不 vendor、不锁 22、账号库退回纯 JS 原子 JSON）
> 与「开箱即用机制交架构侧实现期定」。见 [changelog.md](changelog.md) 变更 9、
> [requirements.md](requirements.md) §11、[decisions.md](decisions.md) §2.1。
>
> **变更 12（窗口系统范围纠正）**：用户明确「多窗口是有拖拽移动、层级、焦点的，
> 有最小化和层级所以任务栏恢复应该也是有的」。旧「基础多窗口不做拖拽 / 层级 /
> 焦点 / 任务栏恢复」作废；窗口升级为**完整桌面窗口系统**，状态主权仍归框架层
> WindowManager。见 [requirements.md](requirements.md) §12、
> [decisions.md](decisions.md) 裁决 24、[changelog.md](changelog.md) 变更 12。
>
> **变更 18 / 裁决 30（2026-12-02）**：运行身份从系统账号 `cotfea` 改为 systemd 用户服务。
> 谁执行 `systemctl --user`，进程和终端 shell 就是谁，且不是 root。配置和数据在该用户的
> XDG 目录。安装脚本不开启 linger。
>
> **变更 19 / 裁决 31**：安装不再依赖 Node.js，deb 不再 `Depends: nodejs`。Node >= 18
> 仍是运行时外部依赖，由启动服务的那个用户提供（含 nvm/fnm/mise 等路径）。
>
> **变更 21 / 裁决 32（2026-12-03）**：`cotfea-service` 在 systemd 用户会话里自行解析 mise
> 的 Node（`installs/node/latest` 或已安装版本里 >= 18 的最新一个），不再要求 mise
> 用户手工设置 `COTFEA_NODE`。
>
> **变更 22 / 裁决 33**：`cotfea-service update server` 与 `cotfea-service update client`
> 分别把那一个包更新到最新已发布 Release。已经是最新则不重装不重启；本地更新则不降级。
>
> **实现状态**：窗口与终端是**本期必须落地的实现项**，非占位、非后续迭代。
> 详见 [requirements.md](requirements.md) §6 与 [acceptance.md](acceptance.md)
> 通过标准；占位仅限后续四组件的桌面图标。

## 文档索引

| 文件 | 内容 | 状态 |
|---|---|---|
| [requirements.md](requirements.md) | 需求基线 v3.1：定义、交付形态、MVP、明确不做、默认待复核、§11 变更 8 决策与 Node 分析、**§12 变更 12 窗口范围纠正** | **已定稿（含变更 12）** |
| [user-stories.md](user-stories.md) | 用户画像、首次旅程、MoSCoW 故事 S1~S14、验收边界、实现期待确认项 | **场景侧 v3 定稿已并入**（变更 10 + 12） |
| [acceptance.md](acceptance.md) | 可判定验收标准 AC-1 ~ AC-21（AC-14、AC-21 作废）；AC-12 / AC-13 按变更 12 扩展窗口能力 | **已合并**（变更 11 + 12） |
| [roadmap.md](roadmap.md) | 后续迭代路线图（五阶段 + 阶段六独立增强项）与框架接入点 | **场景侧 v3 定稿已并入**（变更 10 + 12） |
| [delivery-plan.md](delivery-plan.md) | **《项目交付方案》**：架构总览、API 契约、目录树、裁决 19~23、验证与实施计划；§3.5 按变更 12 补窗口实现口径 | **Phase 2 合成稿，实现与验收总纲** |
| [decisions.md](decisions.md) | 决策与权衡、被否决方案、作废结论、§2.1 Node 定位分析、裁决 19~23 | 主理人裁决记录，已定稿 |
| [changelog.md](changelog.md) | 需求变更记录（变更 9 定稿、10 场景侧回传、11 架构侧回传与裁决） | 持续维护 |

> `user-stories.md` / `roadmap.md` 已于变更 10 并入场景侧 v3 定稿全文；
> `acceptance.md` 已于变更 11 按**裁决 19（不重编 AC 编号）**合并场景侧 v3 的
> 实质判定内容，并于变更 12 按**裁决 24** 扩展 AC-12 / AC-13 的窗口能力判定。
> 场景侧 / 架构侧产出均为已回传的定稿，非新写需求判断。

## 同步维护约定（强制）

1. 任何需求变更，同一次变更内更新 `requirements.md` + `changelog.md`，并同步受影响分册。
2. 任何被否决方案或裁决，写入 `decisions.md`，注明被否决项与理由。
3. 每个里程碑交付，更新 `roadmap.md` 阶段状态与 `acceptance.md` 通过情况。
4. 根仓 `CONTRIBUTING.md`（后续建立）复述本约定；是否加 CI 文档检查 【待确认】。

## 待确认清单

> 变更 9 后：**已定稿项全部关闭**，仅剩实现期 / 后续迭代的开放项。
> ✅ = 已确认定稿；【待确认】 = 有默认值、不回复即冻结。

| # | 项 | 状态 / 结论 |
|---|---|---|
| 1 | 是否单列 `docs/architecture/` 放架构 / ADR | 【待确认】暂不单列，架构裁决并入 `decisions.md` |
| 2 | systemd 运行身份 | ✅ **变更 18 / 裁决 30**：用户服务。谁执行 `systemctl --user` 就是谁，且不是 root。原「专用账号 `cotfea`」作废 |
| 3 | 终端判定命令集 / 审计字段 | 判定命令集 `echo` `whoami` `pwd` `date`；✅ 审计字段本期不做 |
| 4 | 本地存储 | ✅ **方案 A**：纯 JS 原子 JSON（`writeFile` + `rename` + `init.lock` O_EXCL），不用 SQLite / `node:sqlite` |
| 5 | purge 是否清理 server 数据目录 | 【待确认】建议保留 |
| 6 | Bearer token 有效期 / 刷新 / 注销失效 | ✅ **长期有效**：无过期 / 无刷新，登出或删账号才失效，server 持久化、重启保持 |
| 7 | CORS 白名单默认项与配置方式 | ✅ **开箱即用**：0 手工改配置；「默认全拒 + 显式配置」作废 |
| 8 | PTY 回收超时阈值与兜底策略 | ✅ **关窗即杀进程组**，无超时阈值 / 兜底 |
| 9 | 最小化窗口恢复入口 | ✅ **变更 12 纠正**：任务栏 / Dock 恢复纳入本期（原「本期不做任务栏恢复」作废）；最小化 `v-show` 保留实例、点击恢复而非新建 |
| 10 | 后续四组件本期是否仅图标占位、不建 `apps/` 目录 | 【待确认】 |
| 11 | 应用管理是否含 apt 前端 | 【待确认，属后续迭代】 |
| 12 | 两包各 vendor 一份 Node 22 vs 依赖系统 nodejs | ✅ **方案 A，并由变更 19 / 裁决 31 收窄**：Node 仍是外部环境、**不 vendor、不锁 22**；deb **不再** `Depends: nodejs`。安装不需要 Node，启动用户的环境要有 Node >= 18 |
| 13 | server 默认监听地址 | ✅ 默认 `127.0.0.1:8081`，使用者自行反代 |
| 14 | Bearer token 存储位置 / `serverId` 生成 / `apiVersion` 兼容跨度 | 存储位置 ✅（server 持久化）；`serverId` / `apiVersion` 【待确认，架构侧定】 |
| 15 | 窗口实例与会话是否跨刷新 / 服务重启保留 | ✅ 窗口不落盘；会话持久化、重启保持 |
| 16 | 静态资源是否服务端拦截、CSP `connect-src` 联动 | 【待确认，架构侧定】 |
| 17 | 命令白 / 黑名单、命令审计日志、空闲超时、并发 PTY 上限 | ✅ **本期全不做**；AC-21 作废 |
| 18 | 「开箱即用」的具体机制 | ✅ **架构侧实现期选型**，硬约束「0 手工改配置」；候选：默认放行同主机 origin / client 同源反代 `/api/*` / 首次 setup 登记 origin |
| 19 | Node 最低 LTS、账号库落地细节、`node-pty` `.node` ABI 策略 | ✅ 最低 `>= 18`；纯 JSON 账号库；`.node` 由 CI 按目标 Node 大版本 × 双架构编译。**已知限制**：Ubuntu 22.04 官方源仅 Node 12.22.9，需 NodeSource 或改用 Ubuntu 24.04 |
| 20 | 场景侧登记的实现期待确认项（WS 未登录拒绝发生在握手层还是首帧后、反代示例是否随包、bash 配置键名、长期 token 存储形态 / 「删账号即失效」、purge 数据目录、双侧契约具体形式、应用管理是否含 apt 前端） | 【待确认，架构侧定 / 后续迭代】，见 `user-stories.md` §5；不阻塞本期骨架 |

## 环境限制（如实标注）

当时的 Windows 工作站无法启动外部进程（Bash `0xC0000005`；PowerShell 启动原生进程
`AccessViolationException`），故那一轮文档与骨架只能落盘。Node 22.22.2、npm、corepack
在 PATH，当时 pnpm 未安装（CI 用 corepack 启用）。

> **2026-11-28：** 仓库已提交 `pnpm-lock.yaml`、`LICENSE` 与 `NOTICE`。上面那段说的是
> 当时的工作站，不是现在的仓库。CI 可以构建安装包。在线 `install.sh` 只读取已有的
> 稳定 GitHub Release；如果当时没有，它会明确失败。它不会自己打 tag 或发布。

> 本机 Node 22.22.2 是**开发环境事实**，不代表目标机：Debian 12 / Ubuntu 22.04
> 官方源 `nodejs` 分别为 18.19.0 / 12.22.9，见 `decisions.md` §2.1。
