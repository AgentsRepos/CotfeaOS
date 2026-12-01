#!/bin/sh
# Install CotfeaOS (cotfea-server and cotfea-client).
# Linux amd64 and arm64. Node.js >= 18 must already be installed.
#
#   curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh
#   curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- server
#   curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- client
#   sudo ./install.sh --local ./dist
#   sudo ./install.sh --local ./dist client
#   sudo ./install.sh ./dist amd64
#   ./install.sh --download
#   ./install.sh --download server
#
# Online mode reads the latest stable GitHub Release, checks SHA256SUMS, and
# installs over HTTPS. Debian/Ubuntu (dpkg) gets .deb packages. Without dpkg,
# the tarballs are unpacked onto /: they are the package directory trees, not
# a relocatable prefix, and Node is not inside them. There is no ~/.local
# install.
#
# With no server/client argument, both packages are installed or downloaded.
# "server" or "client" selects one package. Naming both is the same as naming
# neither. A directory that is literally named server or client is chosen with
# --local, so those words are not read as a directory on their own.
#
# A local directory (./dist when that directory exists, or --local DIR) is
# installed from the files already there. That path does not contact GitHub.
# It is what a local build and CI use. SHA256SUMS in that directory is required.
#
# systemd units are never enabled or started. First-time setup stays on
# 127.0.0.1 before any reverse proxy (decision 21).
set -eu

REPO="AgentsRepos/CotfeaOS"
API="https://api.github.com/repos/${REPO}/releases/latest"
INSTALL_URL="https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh"

download_only=0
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

die() {
  printf 'CotfeaOS install: %s\n' "$1" >&2
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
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
  sudo ./install.sh --local [DIR] [ARCH] [server|client]
  sudo ./install.sh [DIR] [ARCH] [server|client]
  ./install.sh --download [--arch ARCH] [server|client]

Install CotfeaOS for Linux amd64 or arm64. Node.js >= 18 must already be
installed; the packages do not bundle it. The systemd units are not enabled
or started.

Online install reads the latest stable GitHub Release of ${REPO}, checks
each selected package against that release's SHA256SUMS, and downloads only
over HTTPS. A machine with dpkg gets the .deb packages. A machine without
dpkg gets the checksummed tarballs unpacked onto /, because those archives
are the package trees (absolute paths, the cotfea user, and systemd). There
is no home-directory install.

  --local [DIR]   install packages already in DIR (default: ./dist)
                  and do not contact GitHub. DIR must contain SHA256SUMS.
                  The next word is the directory even when it is named
                  server or client: sudo ./install.sh --local server
  DIR [ARCH]      same as --local. ARCH is amd64 or arm64
  --online        use the latest GitHub Release even if ./dist exists
  --download      save SHA256SUMS and this architecture's packages here
  --arch ARCH     amd64 or arm64 (default: this machine)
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

require_node() {
  if ! command -v node >/dev/null 2>&1; then
    die "Node.js >= 18 is not installed. The packages do not bundle Node (Depends: nodejs (>= 18)).
Debian 12: apt-get install -y nodejs (18.19.0 is enough).
Ubuntu 22.04 ships Node.js 12.22.9, which is too old. Install Node.js >= 18 from NodeSource, or use Ubuntu 24.04."
  fi
  major=$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null) || die "could not read the Node.js version (node -p failed)"
  case "$major" in
    ''|*[!0-9]*) die "could not parse the Node.js version: $(node -v 2>/dev/null || printf 'unknown')" ;;
  esac
  if [ "$major" -lt 18 ]; then
    die "Node.js $(node -v) is older than 18. The packages declare Depends: nodejs (>= 18) and do not bundle Node.
Ubuntu 22.04 ships Node.js 12.22.9. Install Node.js >= 18 from NodeSource, or use Debian 12 / Ubuntu 24.04."
  fi
  printf 'CotfeaOS install: Node.js %s (major %s >= 18), architecture %s\n' "$(node -v)" "$major" "$arch"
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
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 0 ]; then
    sel=' server'
  elif [ "$want_client" -eq 1 ] && [ "$want_server" -eq 0 ]; then
    sel=' client'
  fi
  if [ "$explicit_local" -eq 1 ] || [ "$implicit_local" -eq 1 ]; then
    printf '  sudo ./install.sh --local %s%s\n' "${local_dir:-./dist}" "$sel"
  elif [ -n "$sel" ]; then
    printf '  curl -fsSL %s | sudo sh -s --%s\n' "$INSTALL_URL" "$sel"
  else
    printf '  curl -fsSL %s | sudo sh\n' "$INSTALL_URL"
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
 Node.js >= 18 must already be installed. The packages depend on
 nodejs (>= 18) and do not bundle Node or pin Node 22.
   Debian 12:     apt-get install -y nodejs   (18.19.0 is enough)
   Ubuntu 22.04:  distro Node is 12.22.9, which is not enough.
                  Install Node.js >= 18 from NodeSource, or use Ubuntu 24.04.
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

 Logging in runs a real shell on the server host as the non-root user cotfea.
 Use a trusted network, and put TLS on the reverse proxy.

 裁决 21：先在本机完成首次 setup，再配置反向代理。
   ① 从 cotfea-client 打开 http://127.0.0.1:8080，server 地址填 http://127.0.0.1:8081
   ② 确认完成后再把 server 暴露到局域网 / 公网
 本脚本不 enable、不 start systemd unit。server 只听 127.0.0.1:8081；
 client 默认听 0.0.0.0:8080。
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
}

print_next() {
  printf '%s\n' \
    '=====================================================================' \
    " Installed $(component_phrase). This installer does not enable or start the systemd units." \
    ' postinst / the tarball path only reload systemd when it is running.' \
    '' \
    ' Do this next, in order:' \
    ''
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    cat <<'EOF'
  1) Start both services when you are ready:
       sudo systemctl enable --now cotfea-server cotfea-client

  2) Finish first-time setup on this machine. Open
       http://127.0.0.1:8080
     cotfea-client listens on 0.0.0.0:8080 by default; use the loopback URL
     above for first-time setup. Set the server address to
       http://127.0.0.1:8081
     cotfea-server listens on 127.0.0.1:8081 only.
     Create the administrator and confirm setup finished.

  3) Only then configure a reverse proxy. Doing this earlier exposes the
     uninitialized server to another Origin (decision 21 / 裁决 21).

 Service helper (server package):
   cotfea-service status | start | stop | restart | daemon-reload | env
   Do not run "cotfea-service run" yourself; systemd ExecStart does that.
   systemctl status cotfea-server cotfea-client

 Check:
   ss -ltnp | grep 8081
   curl http://127.0.0.1:8081/api/_core/v1/meta
 8081 should be bound to 127.0.0.1 only.
EOF
  elif [ "$want_server" -eq 1 ]; then
    cat <<'EOF'
  1) Start the server when you are ready:
       sudo systemctl enable --now cotfea-server

  2) cotfea-server listens on 127.0.0.1:8081 only. cotfea-client was not
     installed; that package listens on 0.0.0.0:8080 by default. Finish
     first-time setup from a cotfea-client before any reverse proxy
     (decision 21 / 裁决 21). After the client is installed, open
       http://127.0.0.1:8080
     and set the server address to
       http://127.0.0.1:8081

  3) Only then configure a reverse proxy. Doing this earlier exposes the
     uninitialized server to another Origin.

 Service helper (this package):
   cotfea-service status | start | stop | restart | daemon-reload | env
   Do not run "cotfea-service run" yourself; systemd ExecStart does that.
   systemctl status cotfea-server

 Check:
   ss -ltnp | grep 8081
   curl http://127.0.0.1:8081/api/_core/v1/meta
 8081 should be bound to 127.0.0.1 only.
EOF
  else
    cat <<'EOF'
  1) Start the client when you are ready:
       sudo systemctl enable --now cotfea-client

  2) cotfea-client listens on 0.0.0.0:8080 by default. Open
       http://127.0.0.1:8080
     cotfea-server was not installed. That package listens on
     127.0.0.1:8081 only. Point the page at your cotfea-server. On this
     machine, once that package is installed, the address is
       http://127.0.0.1:8081
     Finish the server's first-time setup before any reverse proxy
     (decision 21 / 裁决 21).

  3) systemctl status cotfea-client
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

read_tag() {
  node -e '
    const fs = require("fs");
    let data;
    try { data = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); }
    catch (e) { process.exit(2); }
    if (!data || typeof data.tag_name !== "string" || !data.tag_name) process.exit(3);
    process.stdout.write(data.tag_name);
  ' "$1"
}

read_asset_url() {
  node -e '
    const fs = require("fs");
    let data;
    try { data = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); }
    catch (e) { process.exit(2); }
    const name = process.argv[2];
    const assets = data && Array.isArray(data.assets) ? data.assets : [];
    const hit = assets.find((a) => a && a.name === name);
    if (!hit || typeof hit.browser_download_url !== "string" || !hit.browser_download_url) process.exit(3);
    process.stdout.write(hit.browser_download_url);
  ' "$1" "$2"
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
  die "AgentsRepos/CotfeaOS has no published GitHub Release yet (the latest-release API returned HTTP ${1}).
Drafts and prereleases are not used. This installer does not create a tag or a GitHub Release.
尚无 GitHub Release。请本地构建后安装，或等待 v* 标签发布。

Build the packages and install that directory without contacting GitHub:
  node scripts/build.mjs --arch ${arch}
  sudo ./install.sh --local ./dist

After a v* tag is pushed, or the Release workflow is run, this works:
  curl -fsSL ${INSTALL_URL} | sudo sh"
}

fetch_latest() {
  need curl
  need node
  body=$tmp/release.json
  code=$(http_get "$body" "$API" api)
  case "$code" in
    200) ;;
    404) die_no_release 404 ;;
    000)
      die "could not reach ${API} over HTTPS. Check DNS and that outbound HTTPS is allowed."
      ;;
    403|429)
      if grep -qi 'rate limit' "$body" 2>/dev/null; then
        die "GitHub API rate limit reached while reading ${API}. Wait and retry, or install a local directory: sudo ./install.sh --local ./dist"
      fi
      die "GitHub API returned HTTP ${code} for ${API}. See https://github.com/${REPO}/releases"
      ;;
    *)
      die "GitHub API returned HTTP ${code} for ${API}. See https://github.com/${REPO}/releases"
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
  printf '%s\n' "$url"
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

warn_nodejs_package() {
  if ! dpkg -s nodejs >/dev/null 2>&1; then
    printf '%s\n' \
      'CotfeaOS install: the nodejs package is not recorded by dpkg (node may come from NodeSource, nvm, or a manual build).' \
      'Depends: nodejs (>= 18) is satisfied only by a package. If dpkg -i fails, install that package or run apt-get -f install.' >&2
  fi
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
      die "apt-get install -f failed. Ubuntu 22.04's nodejs package is 12.22.9 and does not satisfy Depends: nodejs (>= 18). Install Node.js >= 18 from NodeSource, or use Debian 12 / Ubuntu 24.04."
    fi
  fi
  if [ "$want_server" -eq 1 ]; then
    dpkg -s cotfea-server > "$tmp/server.status"
    grep -qxF 'Depends: nodejs (>= 18)' "$tmp/server.status" || die "installed cotfea-server does not declare Depends: nodejs (>= 18)"
  fi
  if [ "$want_client" -eq 1 ]; then
    dpkg -s cotfea-client > "$tmp/client.status"
    grep -qxF 'Depends: nodejs (>= 18)' "$tmp/client.status" || die "installed cotfea-client does not declare Depends: nodejs (>= 18)"
  fi
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    printf 'CotfeaOS install: installed both packages with dpkg\n'
  elif [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: installed cotfea-server with dpkg\n'
  else
    printf 'CotfeaOS install: installed cotfea-client with dpkg\n'
  fi
  if [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: /etc/cotfea/config.json is the server conffile; /var/lib/cotfea is the data directory\n'
  fi
}

member_allowed() {
  case "$1" in
    ./usr|./usr/*) return 0 ;;
    ./etc|./etc/cotfea|./etc/cotfea/*) return 0 ;;
    ./lib|./lib/systemd|./lib/systemd/system) return 0 ;;
    ./lib/systemd/system/cotfea-server.service) return 0 ;;
    ./lib/systemd/system/cotfea-client.service) return 0 ;;
    ./var|./var/lib|./var/lib/cotfea|./var/lib/cotfea/*) return 0 ;;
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
    [ -f "$stage/etc/cotfea/config.json" ] || die "archive is missing etc/cotfea/config.json"
    [ -f "$stage/lib/systemd/system/cotfea-server.service" ] || die "archive is missing cotfea-server.service"
  else
    [ -f "$stage/usr/lib/cotfea-client/serve.mjs" ] || die "archive is missing usr/lib/cotfea-client/serve.mjs"
    [ -d "$stage/usr/share/cotfea-client" ] || die "archive is missing usr/share/cotfea-client"
    [ -f "$stage/lib/systemd/system/cotfea-client.service" ] || die "archive is missing cotfea-client.service"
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

cotfea_user_exists() {
  if command -v getent >/dev/null 2>&1; then
    getent passwd cotfea >/dev/null 2>&1
  else
    grep -q '^cotfea:' /etc/passwd 2>/dev/null
  fi
}

ensure_cotfea_user() {
  if cotfea_user_exists; then
    return 0
  fi
  if command -v adduser >/dev/null 2>&1; then
    adduser --system --group --no-create-home \
      --home /var/lib/cotfea \
      --gecos "CotfeaOS service account" \
      --shell /usr/sbin/nologin cotfea \
      || die "could not create the cotfea system user"
  elif command -v useradd >/dev/null 2>&1; then
    useradd --system --user-group --no-create-home \
      --home-dir /var/lib/cotfea \
      --comment "CotfeaOS service account" \
      --shell /usr/sbin/nologin cotfea \
      || die "could not create the cotfea system user"
  else
    die "adduser or useradd is required to create the cotfea system user"
  fi
}

copy_tree() {
  stage=$1
  dest=$2
  bundle=$tmp/tree-copy.tar
  tar -C "$stage" -cf "$bundle" .
  tar --no-same-owner -C "$dest" -xf "$bundle"
}

apply_trees() {
  ensure_cotfea_user
  kept=0
  if [ "$want_server" -eq 1 ] && [ -f /etc/cotfea/config.json ]; then
    cp -a /etc/cotfea/config.json "$tmp/config.json.keep"
    kept=1
    rm -f "$server_stage/etc/cotfea/config.json"
  fi
  if [ "$want_client" -eq 1 ]; then
    copy_tree "$client_stage" /
  fi
  if [ "$want_server" -eq 1 ]; then
    copy_tree "$server_stage" /
  fi
  if [ "$kept" -eq 1 ]; then
    mkdir -p /etc/cotfea
    mv "$tmp/config.json.keep" /etc/cotfea/config.json
  fi
  if [ "$want_server" -eq 1 ]; then
    if command -v install >/dev/null 2>&1; then
      install -d -o cotfea -g cotfea -m 0750 /var/lib/cotfea
    else
      mkdir -p /var/lib/cotfea
      chown cotfea:cotfea /var/lib/cotfea
      chmod 0750 /var/lib/cotfea
    fi
    if [ ! -x /usr/bin/cotfea-service ]; then
      chmod 755 /usr/bin/cotfea-service
    fi
  fi
  if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload || true
  fi
  if [ "$want_server" -eq 1 ] && [ "$want_client" -eq 1 ]; then
    printf 'CotfeaOS install: unpacked both tarballs onto /\n'
  elif [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: unpacked the cotfea-server tarball onto /\n'
  else
    printf 'CotfeaOS install: unpacked the cotfea-client tarball onto /\n'
  fi
  printf 'CotfeaOS install: these files are not registered with dpkg\n'
  if [ "$want_server" -eq 1 ]; then
    printf 'CotfeaOS install: /etc/cotfea/config.json was kept if it already existed\n'
  fi
}

finish_install() {
  print_banner
  require_root
  if [ "$install_kind" = "deb" ]; then
    warn_nodejs_package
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
  require_node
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
  require_node
  finish_install
}

do_online() {
  require_node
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
