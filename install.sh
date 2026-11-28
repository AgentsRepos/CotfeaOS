#!/usr/bin/env bash
# CotfeaOS 便捷安装脚本：只安装两个 deb，不自动 enable / start。
# 用法: sudo bash install.sh [DEB_DIR] [ARCH]（或 chmod +x 后 sudo ./install.sh）
#   DEB_DIR  含 cotfea-server_<version>_<arch>.deb 与 cotfea-client_<version>_<arch>.deb
#            的目录，默认 ./dist
#   ARCH     amd64 | arm64，默认取 dpkg --print-architecture
set -euo pipefail

DEB_DIR="${1:-./dist}"
ARCH="${2:-$(dpkg --print-architecture)}"

cat <<'BANNER'
=====================================================================
 CotfeaOS 安装前必读（两条前提 / 顺序约束，裁决 21 + 方案 A）
---------------------------------------------------------------------
【约束 1 · Node.js >= 18 是外部环境依赖，deb 不打包 Node、不锁 22】
  两个 deb 均声明 Depends: nodejs (>= 18)。
  · Debian 12 官方源 Node 18.19.0，满足 >= 18。
  · Ubuntu 22.04 官方源仅 Node 12.22.9，**不满足 >= 18**：
    需先启用 NodeSource 安装 Node >= 18，或改用 Ubuntu 24.04。
    这是「运行时前提依赖」，不计入「0 改配置」。

【约束 2 · 先在本机完成首次 setup，再配置反向代理对外】
  cotfea-server 默认仅监听 127.0.0.1:8081（/etc/cotfea/config.json）。
  首次 POST /setup/admin 成功时，会把该请求的 Origin 写入
  /var/lib/cotfea/origins.json 并锁定为唯一白名单项。
  因此顺序必须是：
    ① 先在本机（http://127.0.0.1:8080）完成首次 setup、建立管理员；
    ② 确认 setup 完成后，才配置反向代理把 server 暴露到局域网 / 公网。
  否则未初始化窗口期可能被外部 Origin 抢跑登记（setup Origin 抢跑风险）。

【安全须知】登录 CotfeaOS 即获得该 server 宿主机的真实 shell，
  身份为非 root 系统账号 cotfea；请仅在可信网络、TLS 反代后使用。
=====================================================================
BANNER

# --- 前置检查 ---------------------------------------------------------------
if [ "$(id -u)" -ne 0 ]; then
    echo "错误：dpkg -i 需要 root 权限，请用 sudo 运行本脚本。" >&2
    exit 1
fi

case "$ARCH" in
    amd64|arm64) ;;
    *) echo "错误：不支持的架构 '$ARCH'（仅 amd64 / arm64）。" >&2; exit 1 ;;
esac

if ! command -v node >/dev/null 2>&1; then
    echo "错误：未找到 node。两包依赖 nodejs (>= 18)，且 deb 不打包 Node。" >&2
    echo "  Debian 12:      apt-get install -y nodejs   (18.19.0，满足)" >&2
    echo "  Ubuntu 22.04:  官方源仅 12.22.9 不满足，需先启用 NodeSource 装 Node >= 18，" >&2
    echo "                 或改用 Ubuntu 24.04。" >&2
    exit 1
fi
NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
if [ "$NODE_MAJOR" -lt 18 ]; then
    echo "错误：当前 Node $(node -v) 主版本 $NODE_MAJOR < 18，不满足 Depends: nodejs (>= 18)。" >&2
    echo "  Ubuntu 22.04 官方源仅 Node 12.22.9；请启用 NodeSource 安装 Node >= 18 或改用 Ubuntu 24.04。" >&2
    exit 1
fi
echo "运行时检查：Node $(node -v)（主版本 $NODE_MAJOR >= 18），架构 $ARCH"

if ! dpkg -s nodejs >/dev/null 2>&1; then
    echo "提示：dpkg 中未见 nodejs 包记录（例如 Node 由 nvm / 手动安装）。" >&2
    echo "      deb 的 Depends: nodejs (>= 18) 需由发行版包满足；若 dpkg -i 因依赖失败，" >&2
    echo "      请先安装发行版 nodejs 包（Ubuntu 22.04 用 NodeSource），或执行 apt-get -f install。" >&2
fi

SERVER_DEB="$(ls -1 "$DEB_DIR"/cotfea-server_*_"${ARCH}".deb 2>/dev/null | sort -V | tail -n 1 || true)"
CLIENT_DEB="$(ls -1 "$DEB_DIR"/cotfea-client_*_"${ARCH}".deb 2>/dev/null | sort -V | tail -n 1 || true)"
if [ -z "$SERVER_DEB" ] || [ -z "$CLIENT_DEB" ]; then
    echo "错误：在 $DEB_DIR 未找到匹配架构 $ARCH 的两个 deb：" >&2
    echo "  cotfea-server_<version>_${ARCH}.deb" >&2
    echo "  cotfea-client_<version>_${ARCH}.deb" >&2
    echo "  请从 release 下载对应架构产物，或用 CI 的 node scripts/build.mjs --arch $ARCH 构建。" >&2
    exit 1
fi

# --- 安装（两包互不 Depends，可独立安装；postinst 只 daemon-reload） --------
echo "安装：$CLIENT_DEB"
echo "      $SERVER_DEB"
dpkg -i "$CLIENT_DEB" "$SERVER_DEB"

dpkg -s cotfea-server >/dev/null
dpkg -s cotfea-client >/dev/null
dpkg -s cotfea-server | grep -qxF 'Depends: nodejs (>= 18)'
dpkg -s cotfea-client  | grep -qxF 'Depends: nodejs (>= 18)'
echo "两包安装完成；/etc/cotfea/config.json 为 server 包 conffile，/var/lib/cotfea 为数据目录。"

# --- 明确的后续顺序（本脚本不 enable、不 start） ----------------------------
cat <<'NEXT'
=====================================================================
 安装完成。postinst 只执行了 systemctl daemon-reload，
 两个 unit 当前均【未 enabled、未 running】—— 本脚本不自动启用服务。

 请按以下顺序手动操作：

  1) 启动两服务（时机由你决定）：
       sudo systemctl enable --now cotfea-server cotfea-client

  2) 【先本机 setup】浏览器打开 http://127.0.0.1:8080 ，
     首次填写 server 地址 http://127.0.0.1:8081 ，
     建立管理员并登录，确认初始化完成。

  3) 【再配置反向代理对外】确认第 2 步完成后，才把 server 通过反代
     暴露到局域网 / 公网。顺序颠倒会让未初始化窗口期暴露给外部 Origin。

 服务管理：
   cotfea-service status | start | stop | restart | daemon-reload | env
   （run 由 systemd ExecStart 前台调用，不要手动执行）
   systemctl status cotfea-server cotfea-client

 校验：
   ss -ltnp | grep 8081        # 应仅见 127.0.0.1:8081（非 0.0.0.0）
   curl http://127.0.0.1:8081/api/_core/v1/meta
=====================================================================
NEXT
