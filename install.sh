#!/bin/sh
# Install CotfeaOS (cotfea-server and/or cotfea-client).
# Linux amd64 and arm64. Installing does not require Node.js.
#
#   curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh
#   curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- server
#   curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- client
#   curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- server --github-prefix gh-proxy.example
#   sudo ./install.sh --local ./dist
#   sudo ./install.sh --local ./dist client
#   sudo ./install.sh ./dist amd64
#   ./install.sh --download
#   ./install.sh --download server
#   ./install.sh --print-latest
#
# Online mode reads the latest stable GitHub Release, checks SHA256SUMS, and
# installs over HTTPS. Debian/Ubuntu (dpkg) gets .deb packages. Without dpkg,
# the tarballs are unpacked onto /: they are the package directory trees, not
# a relocatable prefix. Node is not inside them and is not required to
# install. There is no ~/.local install.
#
# With no server/client argument, both packages are installed or downloaded.
# "server" or "client" selects one package. Naming both is the same as naming
# neither. A directory that is literally named server or client is chosen with
# --local, so those words are not read as a directory on their own.
#
# --github-prefix PREFIX (or COTFEA_GITHUB_PROXY) rewrites this script's own GitHub URLs
# from https://HOST/... to https://PREFIX/HOST/.... It applies only to online
# reads (latest release and release assets). sudo may drop the environment, so
# pass --github-prefix on the command line when installing through sudo.
#
# A local directory (./dist when that directory exists, or --local DIR) is
# installed from the files already there. That path does not contact GitHub.
# It is what a local build and CI use. SHA256SUMS in that directory is required.
#
# systemd user units are never enabled or started, and linger is never
# enabled. Whoever later runs systemctl --user owns the process and the
# terminal shell; that is not "whoever ran this installer", and it is not
# root. First-time setup stays on 127.0.0.1 before any reverse proxy
# (decision 21).
set -eu

REPO="AgentsRepos/CotfeaOS"
API="https://api.github.com/repos/${REPO}/releases/latest"
INSTALL_URL="https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh"

download_only=0
print_latest_only=0
force_online=0
explicit_local=0
implicit_local=0
local_dir=
arch=
host_arch=
tag=
version=
tmp=
sums=
payload=
server_payload=
client_payload=
install_kind=
server_stage=
client_stage=
want_server=0
want_client=0
proxy_prefix=${COTFEA_GITHUB_PROXY:-}
proxy_given=0

die() {
  printf 'CotfeaOS install: %s\n' "$1" >&2
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

# The prefix is a host (optionally with a path), with or without https://.
# Reject shell and URL syntax that would change how the rewritten URL is read.
normalize_proxy_prefix() {
  p=$1
  if [ -z "$p" ] && [ "$proxy_given" -eq 0 ]; then
    proxy_prefix=
    return 0
  fi
  case "$p" in
    https://*) p=${p#https://} ;;
    http://*) die "--github-prefix must be HTTPS; pass a host or an https:// prefix, not http://"
  esac
  while :; do
    case "$p" in
      */) p=${p%/} ;;
      *) break ;;
    esac
  done
  case "$p" in
    ''|*[!A-Za-z0-9._~:/+%=-]*)
      die "--github-prefix must be a host or path such as gh-proxy.example (got: ${1})"
      ;;
  esac
  proxy_prefix=$p
}

# https://HOST/... -> https://PREFIX/HOST/...; leave other URLs untouched.
proxied_url() {
  url=$1
  if [ -z "$proxy_prefix" ]; then
    printf '%s' "$url"
    return 0
  fi
  case "$url" in
    https://*) printf 'https://%s/%s' "$proxy_prefix" "${url#https://}" ;;
    *) printf '%s' "$url" ;;
  esac
}

cleanup() {
  t=${tmp:-}
  if [ -n "$t" ] && [ -f "$t/.cotfea-install-tmp" ]; then
    rm -rf "$t"
  fi
}

usage() {
  cat <<EOF
Usage:
  curl -fsSL ${INSTALL_URL} | sudo sh
  curl -fsSL ${INSTALL_URL} | sudo sh -s -- server
  curl -fsSL ${INSTALL_URL} | sudo sh -s -- client
  curl -fsSL ${INSTALL_URL} | sudo sh -s -- server --github-prefix gh-proxy.example
  sudo ./install.sh --local [DIR] [ARCH] [server|client]
  sudo ./install.sh [DIR] [ARCH] [server|client]
  ./install.sh --download [--arch ARCH] [server|client]

Install CotfeaOS for Linux amd64 or arm64. Node.js is not required for this
install and the packages do not depend on it or bundle it. Node.js >= 18 is
required later, in the environment of the user who runs systemctl --user.
The systemd user units are not enabled or started.

Online install reads the latest stable GitHub Release of ${REPO}, checks
each selected package against that release's SHA256SUMS, and downloads only
over HTTPS. A machine with dpkg gets the .deb packages. A machine without
dpkg gets the checksummed tarballs unpacked onto /, because those archives
are the package trees (absolute paths under /usr, including systemd user
units). There is no home-directory install. Config and data are created
later, in the home of the user who starts the service.

  --local [DIR]   install packages already in DIR (default: ./dist)
                  and do not contact GitHub. DIR must contain SHA256SUMS.
                  The next word is the directory even when it is named
                  server or client: sudo ./install.sh --local server
  DIR [ARCH]      same as --local. ARCH is amd64 or arm64
  --online        use the latest GitHub Release even if ./dist exists
  --print-latest  print the latest stable GitHub Release tag and exit.
                  Does not install, does not require root, and does not
                  read a local directory.
  --download      save SHA256SUMS and this architecture's packages here
  --arch ARCH     amd64 or arm64 (default: this machine)
  --github-prefix PREFIX  read this script's GitHub URLs as https://PREFIX/HOST/...
                  --github-prefix=PREFIX works too. For example --github-prefix
                  gh-proxy.example or --github-prefix https://gh-proxy.example.
                  Also read from
                  COTFEA_GITHUB_PROXY when --github-prefix is absent. sudo may drop
                  that variable, so pass --github-prefix when using sudo. No effect
                  on --local, which does not contact GitHub.
  server          only cotfea-server (also --server)
  client          only cotfea-client (also --client)

With no server or client argument, both packages are installed or downloaded.
Passing both names does the same thing. Only the selected package has to be
present, and only that package is downloaded. The two versions are compared
only when both packages are installed.

server and client are not directory names unless they follow --local. A bare
amd64 or arm64 is the architecture, unless that directory already exists and
no other directory was given.

cotfea-server listens on 127.0.0.1:8081 only. cotfea-client listens on
0.0.0.0:8080 by default. After both are installed, finish setup at
http://127.0.0.1:8080 against http://127.0.0.1:8081 before configuring a
reverse proxy.

With no arguments, an existing ./dist directory is installed and GitHub is
not contacted. Otherwise the latest GitHub Release is installed. If no
stable release has been published, the command fails and tells you to build
locally. This script does not create a tag or a GitHub Release.
EOF
}

require_linux() {
  os=$(uname -s 2>/dev/null || printf 'unknown')
  [ "$os" = "Linux" ] || die "only Linux amd64 and arm64 are supported (this system is ${os} $(uname -m 2>/dev/null || printf 'unknown'))"
}

detect_arch() {
  if command -v dpkg >/dev/null 2>&1; then
    deb_arch=$(dpkg --print-architecture 2>/dev/null || true)
    case "$deb_arch" in
      amd64|arm64)
        printf '%s\n' "$deb_arch"
        return 0
        ;;
    esac
  fi
  machine=$(uname -m)
  case "$machine" in
    x86_64|amd64) printf '%s\n' amd64 ;;
    aarch64|arm64) printf '%s\n' arm64 ;;
    *) die "only Linux amd64 and arm64 are supported (this system is Linux ${machine})" ;;
  esac
}

component_phrase() {
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    printf '%s\n' 'cotfea-server and cotfea-client'
  elif [ "$want_server" -eq 1 ]; then
    printf '%s\n' 'cotfea-server'
  else
    printf '%s\n' 'cotfea-client'
  fi
}

rerun_hint() {
  sel=
  proxy_arg=
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 0 ]; then
    sel=' server'
  elif [ "$want_client" -eq 1 ] && [ "$want_server" -eq 0 ]; then
    sel=' client'
  fi
  if [ -n "$proxy_prefix" ]; then
    proxy_arg=" --github-prefix ${proxy_prefix}"
  fi
  if [ "$explicit_local" -eq 1 ] || [ "$implicit_local" -eq 1 ]; then
    printf '  sudo ./install.sh --local %s%s\n' "${local_dir:-./dist}" "$sel"
  elif [ -n "$sel" ]; then
    printf '  curl -fsSL %s | sudo sh -s --%s%s\n' "$INSTALL_URL" "$sel" "$proxy_arg"
  else
    printf '  curl -fsSL %s | sudo sh%s\n' "$INSTALL_URL" "$proxy_arg"
  fi
}

require_root() {
  if [ "$(id -u)" -eq 0 ]; then
    return 0
  fi
  printf '%s\n' \
    'CotfeaOS install: root is required to install CotfeaOS onto the system. This installer does not enable or start the systemd units.' \
    'Re-run as root:' >&2
  rerun_hint >&2
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    printf '%s\n' 'First-time setup is http://127.0.0.1:8080 against server http://127.0.0.1:8081, and only then a reverse proxy.' >&2
  elif [ "$want_server" -eq 1 ]; then
    printf '%s\n' 'cotfea-server listens on 127.0.0.1:8081. Finish first-time setup from a cotfea-client (that package listens on 0.0.0.0:8080) before any reverse proxy.' >&2
  else
    printf '%s\n' 'cotfea-client listens on 0.0.0.0:8080. Point it at a cotfea-server on http://127.0.0.1:8081, and finish that server'\''s first-time setup before any reverse proxy.' >&2
  fi
  exit 1
}

print_banner() {
  cat <<'EOF'
=====================================================================
 CotfeaOS — services left stopped
---------------------------------------------------------------------
 Node.js is not required to install. The packages do not depend on the
 nodejs package, do not bundle Node, and do not pin Node 22.
 Node.js >= 18 is required only when the user who runs systemctl --user
 starts the service. That user's own environment is searched (PATH, nvm,
 fnm, volta, asdf, nodenv, n, mise). The root PATH used by sudo is not.
EOF
  printf ' This run installs: %s\n' "$(component_phrase)"
  cat <<'EOF'

 Listen addresses (package defaults; this installer does not change them):
   cotfea-server   127.0.0.1:8081 only
   cotfea-client   0.0.0.0:8080

 Decision 21: finish first-time setup on the server host before any reverse
 proxy. The first successful POST /setup/admin stores that request's Origin
 as the only allowed origin.
   1. Start the installed service or services when you are ready.
      This script does not enable or start them.
   2. From cotfea-client, open http://127.0.0.1:8080 and complete setup
      against the server at http://127.0.0.1:8081. Use that loopback URL
      for first-time setup even though the client listens on 0.0.0.0.
   3. Only then publish the server through a reverse proxy.
 Reversing that order can let another Origin claim the uninitialized server.

 Logging in runs a real shell on the server host as the Linux user who
 started cotfea-server with systemctl --user. That user is not root.
 Use a trusted network, and put TLS on the reverse proxy.

 裁决 21：先在本机完成首次 setup，再配置反向代理。
   ① 从 cotfea-client 打开 http://127.0.0.1:8080，server 地址填 http://127.0.0.1:8081
   ② 确认完成后再把 server 暴露到局域网 / 公网
 本脚本不 enable、不 start 用户服务，也不执行 loginctl enable-linger。
 server 只听 127.0.0.1:8081；client 默认听 0.0.0.0:8080。
 谁执行 systemctl --user，进程和终端 shell 就是谁，而且不能是 root。
=====================================================================
EOF
}

print_selector_hint() {
  cat <<EOF
 One package at a time (both is still the default):
   curl -fsSL ${INSTALL_URL} | sudo sh -s -- server
   curl -fsSL ${INSTALL_URL} | sudo sh -s -- client
   ./install.sh --download server
   sudo ./install.sh --local ${local_dir:-./dist} client
EOF
  if [ -n "$proxy_prefix" ]; then
    printf " With this run's GitHub proxy: curl -fsSL %s | sudo sh -s -- server --github-prefix %s\n" \
      "$INSTALL_URL" "$proxy_prefix"
  fi
}

print_next() {
  printf '%s\n' \
    '=====================================================================' \
    " Installed $(component_phrase). This installer does not enable or start the systemd user units." \
    ' It does not enable linger. postinst / the tarball path only reload' \
    ' user managers that are already running.' \
    '' \
    ' Installing these files can require root. Starting them must not.' \
    ' Leave this root shell. As the normal user who should own the process' \
    ' and the terminal shell (not root), do this next, in order:' \
    ''
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    cat <<'EOF'
  1) Start both user services when you are ready. Do not use sudo here:
       cotfea-service daemon-reload
       cotfea-service enable --now server
       cotfea-service enable --now client
     The account that runs those commands owns the Node processes and the
     terminal shell. The services refuse to run as root.
     Config: ${XDG_CONFIG_HOME:-~/.config}/cotfea/config.json
     Data:   ${XDG_STATE_HOME:-~/.local/state}/cotfea
     Those directories are created for that user on first start. They are
     not shared, and they are not created by this installer.

  2) To keep them running after that user logs out, an administrator runs
     this once. This installer does not enable linger:
       sudo loginctl enable-linger <that-user>

  3) Finish first-time setup on this machine. Open
       http://127.0.0.1:8080
     cotfea-client listens on 0.0.0.0:8080 by default; use the loopback URL
     above for first-time setup. Set the server address to
       http://127.0.0.1:8081
     cotfea-server listens on 127.0.0.1:8081 only.
     Create the administrator and confirm setup finished.

  4) Only then configure a reverse proxy. Doing this earlier exposes the
     uninitialized server to another Origin (decision 21 / 裁决 21).

 One CLI, one service per command (do not pass both names):
   cotfea-service enable --now server
   cotfea-service enable --now client
   cotfea-service status server
   cotfea-service stop client
   cotfea-service disable server
   cotfea-service daemon-reload
   Do not run "cotfea-service run" yourself; the user unit's ExecStart does that.
   Do not prefix these with sudo. Omitting the service name is an error.

 Check:
   ss -ltnp | grep 8081
   curl http://127.0.0.1:8081/api/_core/v1/meta
 8081 should be bound to 127.0.0.1 only.
 One host can bind 127.0.0.1:8081 only once. A second user's service will
 fail to listen until the first one is stopped. Each user has a separate
 account store under their own state directory.
EOF
  elif [ "$want_server" -eq 1 ]; then
    cat <<'EOF'
  1) Start the server when you are ready. Do not use sudo here:
       cotfea-service daemon-reload
       cotfea-service enable --now server
     The account that runs those commands owns the process and the terminal
     shell. The service refuses to run as root.
     Config: ${XDG_CONFIG_HOME:-~/.config}/cotfea/config.json
     Data:   ${XDG_STATE_HOME:-~/.local/state}/cotfea

  2) To keep it running after that user logs out, an administrator runs this
     once. This installer does not enable linger:
       sudo loginctl enable-linger <that-user>

  3) cotfea-server listens on 127.0.0.1:8081 only. cotfea-client was not
     installed; that package listens on 0.0.0.0:8080 by default. Finish
     first-time setup from a cotfea-client before any reverse proxy
     (decision 21 / 裁决 21). After the client is installed, open
       http://127.0.0.1:8080
     and set the server address to
       http://127.0.0.1:8081

  4) Only then configure a reverse proxy. Doing this earlier exposes the
     uninitialized server to another Origin.

 One CLI, one service per command. This install did not start the client:
   cotfea-service status server
   cotfea-service stop server
   cotfea-service disable server
   cotfea-service daemon-reload
   Do not run "cotfea-service run" yourself; the user unit's ExecStart does that.
   Do not prefix these with sudo.

 Check:
   ss -ltnp | grep 8081
   curl http://127.0.0.1:8081/api/_core/v1/meta
 8081 should be bound to 127.0.0.1 only.
EOF
  else
    cat <<'EOF'
  1) Start the client when you are ready. Do not use sudo here:
       cotfea-service daemon-reload
       cotfea-service enable --now client
     The account that runs those commands owns the process. The service
     refuses to run as root.

  2) To keep it running after that user logs out, an administrator runs this
     once. This installer does not enable linger:
       sudo loginctl enable-linger <that-user>

  3) cotfea-client listens on 0.0.0.0:8080 by default. Open
       http://127.0.0.1:8080
     cotfea-server was not installed. That package listens on
     127.0.0.1:8081 only. Point the page at your cotfea-server. On this
     machine, once that package is installed, the address is
       http://127.0.0.1:8081
     Finish the server's first-time setup before any reverse proxy
     (decision 21 / 裁决 21).

  4) cotfea-service status client
EOF
  fi
  echo
  print_selector_hint
  printf '%s\n' '====================================================================='
}

# http_get DEST URL [api]
# Prints the HTTP status, or 000 when curl cannot complete. Never downloads
# a non-HTTPS URL. Asset downloads omit the GitHub API Accept header so the
# release file is the file, not a JSON document.
http_get() {
  dest=$1
  url=$2
  kind=${3:-}
  case "$url" in
    https://*) ;;
    *)
      printf '000'
      return 0
      ;;
  esac
  if [ "$kind" = "api" ]; then
    code=$(curl -q --proto '=https' --proto-redir '=https' \
      -sS -L --max-redirs 5 --connect-timeout 15 --max-time 60 \
      -o "$dest" -w '%{http_code}' \
      -H 'Accept: application/vnd.github+json' \
      -H 'X-GitHub-Api-Version: 2022-11-28' \
      -- "$url") && rc=0 || rc=$?
  else
    code=$(curl -q --proto '=https' --proto-redir '=https' \
      -sS -L --max-redirs 5 --connect-timeout 15 --max-time 60 \
      -o "$dest" -w '%{http_code}' \
      -- "$url") && rc=0 || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    printf '000'
    return 0
  fi
  printf '%s' "$code" | tr -d '[:space:]'
}

# GitHub release JSON, parsed with awk so installation does not need Node.
# tag_name is unique. An asset URL is the first browser_download_url after
# the matching "name" string (GitHub lists name before that URL; the
# uploader object in between has its own "name", which is not the filename).
read_tag() {
  _tag=$(tr '\n' ' ' < "$1" | awk '
    {
      s = $0
      key = "\"tag_name\""
      while (1) {
        i = index(s, key)
        if (i == 0) exit 3
        rest = substr(s, i + length(key))
        while (length(rest) > 0) {
          c = substr(rest, 1, 1)
          if (c == " " || c == "\t" || c == "\r") { rest = substr(rest, 2); continue }
          break
        }
        if (substr(rest, 1, 1) != ":") { s = substr(s, i + length(key)); continue }
        rest = substr(rest, 2)
        while (length(rest) > 0) {
          c = substr(rest, 1, 1)
          if (c == " " || c == "\t" || c == "\r") { rest = substr(rest, 2); continue }
          break
        }
        if (substr(rest, 1, 1) != "\"") { s = substr(s, i + length(key)); continue }
        rest = substr(rest, 2)
        out = ""
        while (length(rest) > 0) {
          c = substr(rest, 1, 1)
          if (c == "\\") { out = out substr(rest, 2, 1); rest = substr(rest, 3); continue }
          if (c == "\"") { printf "%s", out; exit 0 }
          out = out c
          rest = substr(rest, 2)
        }
        exit 2
      }
    }
  ') || return $?
  [ -n "$_tag" ] || return 3
  printf '%s' "$_tag"
}

read_asset_url() {
  _url=$(tr '\n' ' ' < "$1" | awk -v want="$2" '
    {
      s = $0
      key = "\"name\""
      while (1) {
        i = index(s, key)
        if (i == 0) exit 3
        rest = substr(s, i + length(key))
        while (length(rest) > 0) {
          c = substr(rest, 1, 1)
          if (c == " " || c == "\t" || c == "\r") { rest = substr(rest, 2); continue }
          break
        }
        if (substr(rest, 1, 1) != ":") { s = substr(s, i + length(key)); continue }
        rest = substr(rest, 2)
        while (length(rest) > 0) {
          c = substr(rest, 1, 1)
          if (c == " " || c == "\t" || c == "\r") { rest = substr(rest, 2); continue }
          break
        }
        if (substr(rest, 1, 1) != "\"") { s = substr(s, i + length(key)); continue }
        rest = substr(rest, 2)
        val = ""
        while (length(rest) > 0) {
          c = substr(rest, 1, 1)
          if (c == "\\") { val = val substr(rest, 2, 1); rest = substr(rest, 3); continue }
          if (c == "\"") { rest = substr(rest, 2); break }
          val = val c
          rest = substr(rest, 2)
        }
        if (val != want) { s = rest; continue }
        ukey = "\"browser_download_url\""
        j = index(rest, ukey)
        if (j == 0) exit 3
        urest = substr(rest, j + length(ukey))
        while (length(urest) > 0) {
          c = substr(urest, 1, 1)
          if (c == " " || c == "\t" || c == "\r") { urest = substr(urest, 2); continue }
          break
        }
        if (substr(urest, 1, 1) != ":") exit 3
        urest = substr(urest, 2)
        while (length(urest) > 0) {
          c = substr(urest, 1, 1)
          if (c == " " || c == "\t" || c == "\r") { urest = substr(urest, 2); continue }
          break
        }
        if (substr(urest, 1, 1) != "\"") exit 3
        urest = substr(urest, 2)
        url = ""
        while (length(urest) > 0) {
          c = substr(urest, 1, 1)
          if (c == "\\") { url = url substr(urest, 2, 1); urest = substr(urest, 3); continue }
          if (c == "\"") break
          url = url c
          urest = substr(urest, 2)
        }
        if (url == "") exit 3
        printf "%s", url
        exit 0
      }
    }
  ') || return $?
  [ -n "$_url" ] || return 3
  printf '%s' "$_url"
}

accept_version() {
  case "$1" in
    ""|*[!0-9A-Za-z._~+-]*) return 1 ;;
  esac
  case "$1" in
    [0-9]*) return 0 ;;
  esac
  return 1
}

die_no_release() {
  api_url=$(proxied_url "$API")
  proxy_arg=
  if [ -n "$proxy_prefix" ]; then
    proxy_arg=" --github-prefix ${proxy_prefix}"
  fi
  die "AgentsRepos/CotfeaOS has no published GitHub Release yet (the latest-release API returned HTTP ${1} from ${api_url}).
Drafts and prereleases are not used. This installer does not create a tag or a GitHub Release.
尚无 GitHub Release。请本地构建后安装，或等待 v* 标签发布。

Build the packages and install that directory without contacting GitHub:
  node scripts/build.mjs --arch ${arch}
  sudo ./install.sh --local ./dist

After a v* tag is pushed, or the Release workflow is run, this works:
  curl -fsSL ${INSTALL_URL} | sudo sh${proxy_arg}"
}

fetch_latest() {
  need curl
  need awk
  body=$tmp/release.json
  api_url=$(proxied_url "$API")
  code=$(http_get "$body" "$api_url" api)
  case "$code" in
    200) ;;
    404) die_no_release 404 ;;
    000)
      die "could not reach ${api_url} over HTTPS. Check DNS and that outbound HTTPS is allowed."
      ;;
    403|429)
      if grep -qi 'rate limit' "$body" 2>/dev/null; then
        die "GitHub API rate limit reached while reading ${api_url}. Wait and retry, or install a local directory: sudo ./install.sh --local ./dist"
      fi
      die "GitHub API returned HTTP ${code} for ${api_url}. See https://github.com/${REPO}/releases"
      ;;
    *)
      die "GitHub API returned HTTP ${code} for ${api_url}. See https://github.com/${REPO}/releases"
      ;;
  esac
  tag=$(read_tag "$body") || die "GitHub returned HTTP 200 but no usable release tag. See https://github.com/${REPO}/releases"
  case "$tag" in
    v*) version=${tag#v} ;;
    *) version=$tag ;;
  esac
  accept_version "$version" || die "unexpected release tag: ${tag}"
}

checksum_of() {
  name=$1
  sums_file=$2
  # length() instead of a brace interval: Debian 12 mawk does not treat
  # brace intervals as syntax, so a real SHA256SUMS line would look missing.
  awk -v name="$name" '
    {
      hash = $1
      fname = $2
      gsub(/\r/, "", fname)
      sub(/^\*/, "", fname)
      if (fname == name && length(hash) == 64 && hash ~ /^[0-9a-fA-F]+$/) {
        print hash
        found = 1
        exit
      }
    }
    END { if (!found) exit 1 }
  ' "$sums_file"
}

file_matches() {
  file=$1
  name=$2
  sums_file=$3
  expected=$(checksum_of "$name" "$sums_file" 2>/dev/null) || return 1
  actual=$(sha256sum "$file" | awk 'NR==1 { print $1 }') || return 1
  expected=$(printf '%s' "$expected" | tr 'A-F' 'a-f')
  actual=$(printf '%s' "$actual" | tr 'A-F' 'a-f')
  [ -n "$expected" ] && [ -n "$actual" ] && [ "$expected" = "$actual" ]
}

verify_file() {
  file=$1
  name=$2
  sums_file=$3
  need sha256sum
  if ! file_matches "$file" "$name" "$sums_file"; then
    if ! checksum_of "$name" "$sums_file" >/dev/null 2>&1; then
      die "SHA256SUMS has no entry for ${name}. Refusing to install it."
    fi
    die "checksum mismatch for ${name}"
  fi
  printf 'CotfeaOS install: verified %s\n' "$name"
}

require_https_url() {
  case "$1" in
    https://[![:space:]]*) return 0 ;;
  esac
  return 1
}

asset_url() {
  name=$1
  url=$(read_asset_url "$tmp/release.json" "$name") || die "latest release ${tag} has no asset named ${name}"
  require_https_url "$url" || die "refusing non-HTTPS download URL for ${name}"
  proxied_url "$url"
  printf '\n'
}

download_url() {
  url=$1
  dest=$2
  require_https_url "$url" || die "refusing non-HTTPS download URL: ${url}"
  code=$(http_get "$dest" "$url")
  case "$code" in
    200) ;;
    000) die "download failed (could not reach the release file over HTTPS)" ;;
    404) die "download failed for $(basename "$dest") (HTTP 404). The release asset is missing." ;;
    *) die "download failed for $(basename "$dest") (HTTP ${code})" ;;
  esac
}

download_sums() {
  sums_url=$(asset_url "SHA256SUMS")
  sums=$tmp/SHA256SUMS
  download_url "$sums_url" "$sums"
  if ! awk 'NF >= 2 && length($1) == 64 && $1 ~ /^[0-9a-fA-F]+$/ { found=1; exit } END { if (!found) exit 1 }' "$sums"; then
    die "the downloaded SHA256SUMS has no package checksums. Refusing to install."
  fi
  printf 'CotfeaOS install: downloaded SHA256SUMS for %s\n' "$tag"
}

take_file() {
  name=$1
  url=$2
  if [ -f "./$name" ] && file_matches "./$name" "$name" "$sums"; then
    printf 'CotfeaOS install: using local %s\n' "$name"
    payload=./$name
    return 0
  fi
  if [ -f "./$name" ]; then
    printf 'CotfeaOS install: local %s failed verification against the GitHub Release, downloading\n' "$name" >&2
  fi
  payload=$tmp/$name
  download_url "$url" "$payload"
  verify_file "$payload" "$name" "$sums"
}

save_asset() {
  name=$1
  checksum_of "$name" "$sums" >/dev/null || die "release ${tag} SHA256SUMS has no ${name}"
  if [ -f "./$name" ] && file_matches "./$name" "$name" "$sums"; then
    printf 'CotfeaOS install: %s already in the current directory\n' "$name"
    return 0
  fi
  url=$(asset_url "$name")
  download_url "$url" "$tmp/$name"
  verify_file "$tmp/$name" "$name" "$sums"
  mv "$tmp/$name" "./$name"
  printf 'CotfeaOS install: saved %s\n' "$name"
}

latest_named() {
  dir=$1
  pattern=$2
  find "$dir" -maxdepth 1 -type f -name "$pattern" | sort -V | tail -n 1
}

pkg_version() {
  base=$(basename "$1")
  arch_name=$2
  base=${base%.deb}
  base=${base%.tar.gz}
  base=${base%"_${arch_name}"}
  case "$base" in
    cotfea-server_*) printf '%s\n' "${base#cotfea-server_}" ;;
    cotfea-client_*) printf '%s\n' "${base#cotfea-client_}" ;;
    *) return 1 ;;
  esac
}

install_debs() {
  dpkg_ok=0
  if [ "$want_client" -eq 1 ]; then
    printf 'CotfeaOS install: installing %s\n' "$(basename "$client_payload")"
  fi
  if [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: installing %s\n' "$(basename "$server_payload")"
  fi
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    if dpkg -i "$client_payload" "$server_payload"; then
      dpkg_ok=1
    fi
  elif [ "$want_server" -eq 1 ]; then
    if dpkg -i "$server_payload"; then
      dpkg_ok=1
    fi
  elif dpkg -i "$client_payload"; then
    dpkg_ok=1
  fi
  if [ "$dpkg_ok" -eq 0 ]; then
    if ! command -v apt-get >/dev/null 2>&1; then
      die "dpkg -i failed and apt-get is not available to fix dependencies"
    fi
    printf 'CotfeaOS install: dpkg reported a dependency problem; running apt-get install -f\n' >&2
    if ! DEBIAN_FRONTEND=noninteractive apt-get install -f -y; then
      die "apt-get install -f failed. These packages do not depend on nodejs; fix the reported dependency and retry."
    fi
  fi
  if [ "$want_server" -eq 1 ]; then
    dpkg -s cotfea-server > "$tmp/server.status"
    if grep -E -q '^Depends:.*nodejs' "$tmp/server.status"; then
      die "installed cotfea-server declares a dependency on nodejs. Installation must not require Node.js."
    fi
  fi
  if [ "$want_client" -eq 1 ]; then
    dpkg -s cotfea-client > "$tmp/client.status"
    if grep -E -q '^Depends:.*nodejs' "$tmp/client.status"; then
      die "installed cotfea-client declares a dependency on nodejs. Installation must not require Node.js."
    fi
  fi
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    printf 'CotfeaOS install: installed both packages with dpkg\n'
  elif [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: installed cotfea-server with dpkg\n'
  else
    printf 'CotfeaOS install: installed cotfea-client with dpkg\n'
  fi
  if [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: server config and data are created for the user who starts the service (default ~/.config/cotfea and ~/.local/state/cotfea)\n'
  fi
}

member_allowed() {
  case "$1" in
    ./usr|./usr/*) return 0 ;;
  esac
  return 1
}

assert_archive_members() {
  archive=$1
  list=$tmp/tar-list
  tar -tzf "$archive" > "$list" || die "could not read archive $(basename "$archive")"
  if [ ! -s "$list" ]; then
    die "archive is empty: $(basename "$archive")"
  fi
  while IFS= read -r member || [ -n "$member" ]; do
    [ -n "$member" ] || continue
    case "$member" in
      /*) die "refusing absolute archive path: ${member}" ;;
    esac
    rest=$member
    while [ -n "$rest" ]; do
      seg=${rest%%/*}
      if [ "$seg" = ".." ]; then
        die "refusing archive path with ..: ${member}"
      fi
      case "$rest" in
        */*) rest=${rest#*/} ;;
        *) rest= ;;
      esac
    done
    case "$member" in
      .|./) continue ;;
    esac
    norm=$member
    case "$norm" in
      */) norm=${norm%/} ;;
    esac
    case "$norm" in
      ./*) ;;
      *) norm=./$norm ;;
    esac
    member_allowed "$norm" || die "refusing unexpected archive path in $(basename "$archive"): ${member}"
  done < "$list"

  tv=$tmp/tar-tv
  tar -tvzf "$archive" > "$tv" || die "could not list archive $(basename "$archive")"
  bad=$(awk '$1 ~ /^[lhbc]/ { print; exit }' "$tv")
  if [ -n "$bad" ]; then
    die "refusing symlink, hard link, or device in $(basename "$archive"): ${bad}"
  fi
}

prepare_tree() {
  archive=$1
  stage=$2
  kind=$3
  need tar
  assert_archive_members "$archive"
  rm -rf "$stage"
  mkdir -p "$stage"
  tar --no-same-owner -xzf "$archive" -C "$stage"
  links=$(find "$stage" -type l -print)
  if [ -n "$links" ]; then
    die "archive contains a symlink: ${links}"
  fi
  if [ "$kind" = "server" ]; then
    [ -f "$stage/usr/lib/cotfea-server/server.mjs" ] || die "archive is missing usr/lib/cotfea-server/server.mjs"
    [ -f "$stage/usr/bin/cotfea-service" ] || die "archive is missing usr/bin/cotfea-service"
    [ -f "$stage/usr/lib/cotfea-server/cotfea-service" ] || die "archive is missing usr/lib/cotfea-server/cotfea-service"
    [ -f "$stage/usr/lib/cotfea-server/resolve-node.sh" ] || die "archive is missing resolve-node.sh"
    [ -f "$stage/usr/lib/cotfea-server/config.example.json" ] || die "archive is missing config.example.json"
    [ -f "$stage/usr/lib/systemd/user/cotfea-server.service" ] || die "archive is missing cotfea-server.service"
  else
    [ -f "$stage/usr/lib/cotfea-client/serve.mjs" ] || die "archive is missing usr/lib/cotfea-client/serve.mjs"
    [ -d "$stage/usr/share/cotfea-client" ] || die "archive is missing usr/share/cotfea-client"
    [ -f "$stage/usr/lib/cotfea-client/cotfea-service" ] || die "archive is missing usr/lib/cotfea-client/cotfea-service"
    [ -f "$stage/usr/lib/cotfea-client/resolve-node.sh" ] || die "archive is missing resolve-node.sh"
    [ -f "$stage/usr/lib/systemd/user/cotfea-client.service" ] || die "archive is missing cotfea-client.service"
  fi
}

prepare_selected_trees() {
  if [ "$want_server" -eq 1 ]; then
    server_stage=$tmp/server-tree
    prepare_tree "$server_payload" "$server_stage" server
  fi
  if [ "$want_client" -eq 1 ]; then
    client_stage=$tmp/client-tree
    prepare_tree "$client_payload" "$client_stage" client
  fi
}

# Reload already-running user managers so the new unit files are visible.
# Does not enable, start, or enable-linger. Install-time identity is not
# the runtime identity.
reload_user_managers() {
  [ -d /run/systemd/system ] || return 0
  command -v systemctl >/dev/null 2>&1 || return 0
  command -v runuser >/dev/null 2>&1 || return 0
  command -v getent >/dev/null 2>&1 || return 0
  for dir in /run/user/*; do
    [ -d "$dir" ] || continue
    uid=${dir##*/}
    case "$uid" in
      ''|*[!0-9]*) continue ;;
    esac
    [ -S "$dir/systemd/private" ] || continue
    user=$(getent passwd "$uid" | awk -F: 'NR==1 { print $1; exit }')
    [ -n "$user" ] || continue
    runuser -u "$user" -- env XDG_RUNTIME_DIR="$dir" \
      systemctl --user daemon-reload >/dev/null 2>&1 || true
  done
}

copy_tree() {
  stage=$1
  dest=$2
  bundle=$tmp/tree-copy.tar
  tar -C "$stage" -cf "$bundle" .
  tar --no-same-owner -C "$dest" -xf "$bundle"
}

apply_trees() {
  if [ "$want_client" -eq 1 ]; then
    copy_tree "$client_stage" /
  fi
  if [ "$want_server" -eq 1 ]; then
    copy_tree "$server_stage" /
  fi
  if [ "$want_server" -eq 1 ]; then
    if [ ! -x /usr/bin/cotfea-service ]; then
      chmod 755 /usr/bin/cotfea-service
    fi
    if [ -f /usr/lib/cotfea-server/cotfea-service ] && [ ! -x /usr/lib/cotfea-server/cotfea-service ]; then
      chmod 755 /usr/lib/cotfea-server/cotfea-service
    fi
  fi
  if [ "$want_client" -eq 1 ] && [ -f /usr/lib/cotfea-client/cotfea-service ]; then
    if [ ! -x /usr/lib/cotfea-client/cotfea-service ]; then
      chmod 755 /usr/lib/cotfea-client/cotfea-service
    fi
    if [ ! -e /usr/bin/cotfea-service ]; then
      ln -sfn /usr/lib/cotfea-client/cotfea-service /usr/bin/cotfea-service
    fi
  fi
  reload_user_managers
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    printf 'CotfeaOS install: unpacked both tarballs onto /\n'
  elif [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: unpacked the cotfea-server tarball onto /\n'
  else
    printf 'CotfeaOS install: unpacked the cotfea-client tarball onto /\n'
  fi
  printf 'CotfeaOS install: these files are not registered with dpkg\n'
  printf 'CotfeaOS install: no system account was created. Config and data belong to the user who starts the service.\n'
}

finish_install() {
  print_banner
  require_root
  if [ "$install_kind" = "deb" ]; then
    install_debs
  else
    apply_trees
  fi
  print_next
}

names_for_release() {
  server_deb="cotfea-server_${version}_${arch}.deb"
  client_deb="cotfea-client_${version}_${arch}.deb"
  server_tar="cotfea-server_${version}_${arch}.tar.gz"
  client_tar="cotfea-client_${version}_${arch}.tar.gz"
}

do_download() {
  fetch_latest
  printf 'CotfeaOS install: latest stable release is %s (%s), %s\n' "$tag" "$arch" "$(component_phrase)"
  download_sums
  names_for_release
  if [ "$want_server" -eq 1 ]; then
    save_asset "$server_deb"
    save_asset "$server_tar"
  fi
  if [ "$want_client" -eq 1 ]; then
    save_asset "$client_deb"
    save_asset "$client_tar"
  fi
  need cmp
  if [ -f ./SHA256SUMS ] && cmp -s ./SHA256SUMS "$sums"; then
    printf 'CotfeaOS install: SHA256SUMS already matches %s\n' "$tag"
  else
    if [ -f ./SHA256SUMS ]; then
      printf 'CotfeaOS install: replacing local SHA256SUMS; it does not match %s\n' "$tag" >&2
    fi
    cp "$sums" ./SHA256SUMS
    printf 'CotfeaOS install: saved SHA256SUMS\n'
  fi
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    printf 'CotfeaOS install: SHA256SUMS and the %s packages are in the current directory\n' "$arch"
  else
    printf 'CotfeaOS install: SHA256SUMS and the %s %s package files are in the current directory\n' "$arch" "$(component_phrase)"
  fi
}

select_local_packages() {
  kind=$1
  ext=$2
  server_payload=
  client_payload=
  if [ "$want_server" -eq 1 ]; then
    server_payload=$(latest_named "$local_dir" "cotfea-server_*_${arch}.${ext}")
    if [ -z "$server_payload" ]; then
      return 1
    fi
    pkg_version "$server_payload" "$arch" >/dev/null || die "unrecognized package name: $(basename "$server_payload")"
  fi
  if [ "$want_client" -eq 1 ]; then
    client_payload=$(latest_named "$local_dir" "cotfea-client_*_${arch}.${ext}")
    if [ -z "$client_payload" ]; then
      return 1
    fi
    pkg_version "$client_payload" "$arch" >/dev/null || die "unrecognized package name: $(basename "$client_payload")"
  fi
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    sv=$(pkg_version "$server_payload" "$arch") || die "unrecognized package name: $(basename "$server_payload")"
    cv=$(pkg_version "$client_payload" "$arch") || die "unrecognized package name: $(basename "$client_payload")"
    if [ "$sv" != "$cv" ]; then
      die "cotfea-server ${sv} does not match cotfea-client ${cv} in ${local_dir}. Install one version of both packages."
    fi
  fi
  if [ "$want_server" -eq 1 ]; then
    verify_file "$server_payload" "$(basename "$server_payload")" "$sums"
  fi
  if [ "$want_client" -eq 1 ]; then
    verify_file "$client_payload" "$(basename "$client_payload")" "$sums"
  fi
  install_kind=$kind
  return 0
}

die_missing_local() {
  ext=$1
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    if [ "$ext" = "deb" ]; then
      die "no matching .deb pair for ${arch} in ${local_dir}.
Expected cotfea-server_<version>_${arch}.deb and cotfea-client_<version>_${arch}.deb, plus SHA256SUMS.
Build them with: node scripts/build.mjs --arch ${arch}
On a Debian/Ubuntu machine the .deb packages are required; tarballs are not a substitute."
    fi
    die "dpkg is not available, and ${local_dir} has no matching .tar.gz pair for ${arch}."
  fi
  if [ "$want_server" -eq 1 ]; then
    die "no cotfea-server ${ext} for ${arch} in ${local_dir}.
Expected cotfea-server_<version>_${arch}.${ext}, plus SHA256SUMS.
cotfea-client is not required when only the server is selected."
  fi
  die "no cotfea-client ${ext} for ${arch} in ${local_dir}.
Expected cotfea-client_<version>_${arch}.${ext}, plus SHA256SUMS.
cotfea-server is not required when only the client is selected."
}

do_local() {
  if [ "$implicit_local" -eq 1 ]; then
    printf 'CotfeaOS install: using %s (not contacting GitHub). Pass --online to install the latest GitHub Release instead.\n' "$local_dir"
  else
    printf 'CotfeaOS install: using %s (not contacting GitHub)\n' "$local_dir"
  fi
  if [ ! -d "$local_dir" ]; then
    die "local package directory does not exist: ${local_dir}
Build packages with: node scripts/build.mjs --arch ${arch}
Or, after a GitHub Release exists: curl -fsSL ${INSTALL_URL} | sudo sh"
  fi
  sums=$local_dir/SHA256SUMS
  if [ ! -f "$sums" ]; then
    die "refusing to install ${local_dir} without SHA256SUMS. scripts/build.mjs writes that file next to the packages."
  fi
  if command -v dpkg >/dev/null 2>&1; then
    if ! select_local_packages deb deb; then
      die_missing_local deb
    fi
  else
    printf 'CotfeaOS install: dpkg is not available; using the checksummed tarballs in %s\n' "$local_dir" >&2
    if ! select_local_packages tar 'tar.gz'; then
      die_missing_local 'tar.gz'
    fi
    prepare_selected_trees
  fi
  finish_install
}

do_online() {
  fetch_latest
  printf 'CotfeaOS install: latest stable release is %s (%s), %s\n' "$tag" "$arch" "$(component_phrase)"
  download_sums
  names_for_release
  if command -v dpkg >/dev/null 2>&1; then
    install_kind=deb
    if [ "$want_server" -eq 1 ]; then
      checksum_of "$server_deb" "$sums" >/dev/null || die "release ${tag} SHA256SUMS has no ${server_deb}. Refusing to install an unverified package."
    fi
    if [ "$want_client" -eq 1 ]; then
      checksum_of "$client_deb" "$sums" >/dev/null || die "release ${tag} SHA256SUMS has no ${client_deb}. Refusing to install an unverified package."
    fi
    if [ "$want_server" -eq 1 ]; then
      server_url=$(asset_url "$server_deb")
      take_file "$server_deb" "$server_url"
      server_payload=$payload
    fi
    if [ "$want_client" -eq 1 ]; then
      client_url=$(asset_url "$client_deb")
      take_file "$client_deb" "$client_url"
      client_payload=$payload
    fi
  else
    printf 'CotfeaOS install: dpkg is not available; the checksummed tarballs will be unpacked onto /\n' >&2
    install_kind=tar
    if [ "$want_server" -eq 1 ]; then
      checksum_of "$server_tar" "$sums" >/dev/null || die "release ${tag} SHA256SUMS has no ${server_tar}. Refusing to install an unverified archive."
    fi
    if [ "$want_client" -eq 1 ]; then
      checksum_of "$client_tar" "$sums" >/dev/null || die "release ${tag} SHA256SUMS has no ${client_tar}. Refusing to install an unverified archive."
    fi
    if [ "$want_server" -eq 1 ]; then
      server_url=$(asset_url "$server_tar")
      take_file "$server_tar" "$server_url"
      server_payload=$payload
    fi
    if [ "$want_client" -eq 1 ]; then
      client_url=$(asset_url "$client_tar")
      take_file "$client_tar" "$client_url"
      client_payload=$payload
    fi
    prepare_selected_trees
  fi
  finish_install
}

take_positional() {
  case "$1" in
    server)
      want_server=1
      ;;
    client)
      want_client=1
      ;;
    amd64|arm64)
      # A bare architecture is the arch. It is a directory only when that
      # directory exists and no directory has been chosen yet. This keeps
      # "./install.sh ./dist amd64" and "./install.sh amd64" (when ./amd64
      # exists) working, and lets "server amd64" mean the server package.
      if [ "$explicit_local" -eq 0 ] && [ -z "$local_dir" ] && [ -d "$1" ]; then
        local_dir=$1
        explicit_local=1
      elif [ -z "$arch" ]; then
        arch=$1
      elif [ "$explicit_local" -eq 0 ] && [ -z "$local_dir" ]; then
        local_dir=$1
        explicit_local=1
      else
        die "unknown argument: $1"
      fi
      ;;
    *)
      if [ "$explicit_local" -eq 0 ] && [ -z "$local_dir" ]; then
        local_dir=$1
        explicit_local=1
      elif [ -z "$arch" ]; then
        arch=$1
      else
        die "unknown argument: $1"
      fi
      ;;
  esac
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help)
        usage
        exit 0
        ;;
      --download)
        download_only=1
        shift
        ;;
      --online)
        force_online=1
        shift
        ;;
      --print-latest)
        print_latest_only=1
        shift
        ;;
      --server)
        want_server=1
        shift
        ;;
      --client)
        want_client=1
        shift
        ;;
      --local)
        explicit_local=1
        shift
        # The next word is the directory, including a directory named
        # server or client. amd64/arm64 stay an architecture when no such
        # directory exists, matching the previous --local rule.
        if [ $# -gt 0 ]; then
          case "$1" in
            -*)
              ;;
            amd64|arm64)
              if [ -d "$1" ]; then
                local_dir=$1
                shift
              fi
              ;;
            *)
              local_dir=$1
              shift
              ;;
          esac
        fi
        if [ -z "$local_dir" ]; then
          local_dir=./dist
        fi
        ;;
      --arch)
        [ $# -ge 2 ] || die "--arch needs amd64 or arm64"
        arch=$2
        shift 2
        ;;
      --arch=*)
        arch=${1#--arch=}
        shift
        ;;
      --github-prefix)
        [ $# -ge 2 ] || die "--github-prefix needs a prefix (host or https:// URL)"
        proxy_prefix=$2
        proxy_given=1
        shift 2
        ;;
      --github-prefix=*)
        proxy_prefix=${1#--github-prefix=}
        proxy_given=1
        shift
        ;;
      --)
        shift
        break
        ;;
      -*)
        die "unknown argument: $1"
        ;;
      *)
        take_positional "$1"
        shift
        ;;
    esac
  done
  while [ $# -gt 0 ]; do
    take_positional "$1"
    shift
  done
  normalize_proxy_prefix "$proxy_prefix"
  if [ "$print_latest_only" -eq 1 ]; then
    if [ "$explicit_local" -eq 1 ] || [ "$download_only" -eq 1 ] || [ "$force_online" -eq 1 ] || [ -n "$arch" ] || [ "$want_server" -eq 1 ] || [ "$want_client" -eq 1 ]; then
      die "--print-latest prints the latest GitHub Release tag and takes no other arguments"
    fi
    return 0
  fi
  if [ "$want_server" -eq 0 ] && [ "$want_client" -eq 0 ]; then
    want_server=1
    want_client=1
  fi
  if [ "$force_online" -eq 1 ] && [ "$explicit_local" -eq 1 ]; then
    die "--online and a local directory cannot be combined"
  fi
  if [ "$download_only" -eq 1 ] && [ "$explicit_local" -eq 1 ]; then
    die "--download saves the GitHub Release into the current directory; it does not install a local directory"
  fi
}

main() {
  parse_args "$@"
  require_linux
  if [ "$print_latest_only" -eq 1 ]; then
    host_arch=$(detect_arch)
    arch=$host_arch
    trap cleanup EXIT INT TERM
    tmp=$(mktemp -d)
    : > "$tmp/.cotfea-install-tmp"
    fetch_latest
    printf '%s\n' "$tag"
    exit 0
  fi
  host_arch=$(detect_arch)
  if [ -z "$arch" ]; then
    arch=$host_arch
  fi
  case "$arch" in
    amd64|arm64) ;;
    *) die "unsupported architecture: ${arch} (only amd64 or arm64)" ;;
  esac

  if [ "$download_only" -eq 1 ]; then
    mode=download
  elif [ "$explicit_local" -eq 1 ]; then
    mode=local
    [ -n "$local_dir" ] || local_dir=./dist
  elif [ "$force_online" -eq 1 ]; then
    mode=online
  elif [ -d ./dist ]; then
    mode=local
    local_dir=./dist
    implicit_local=1
  else
    mode=online
  fi

  if [ "$mode" != "download" ] && [ "$arch" != "$host_arch" ]; then
    die "this machine is ${host_arch}; refusing to install ${arch} packages. Use --download --arch ${arch} to save them without installing."
  fi

  trap cleanup EXIT INT TERM
  tmp=$(mktemp -d)
  : > "$tmp/.cotfea-install-tmp"

  case "$mode" in
    download) do_download ;;
    local) do_local ;;
    online) do_online ;;
    *) die "internal error: unknown mode" ;;
  esac
}

main "$@"
