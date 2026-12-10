#!/bin/sh
# shellcheck disable=SC2016
# Hermetic checks for install.sh. No GitHub Release is created, and nothing
# is installed onto the system. A final live call only reads the public
# latest-release API and must stop before dpkg or tar extraction onto /.
set -eu

if [ "$(id -u)" -eq 0 ]; then
  echo "run scripts/test-install.sh as a normal user" >&2
  exit 1
fi

ROOT=$(unset CDPATH; cd -- "$(dirname "$0")/.." && pwd)
INSTALL=$ROOT/install.sh
ORIG_PATH=$PATH
WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT INT TERM

if command -v dpkg >/dev/null 2>&1; then
  HOST=$(dpkg --print-architecture)
else
  case $(uname -m) in
    x86_64|amd64) HOST=amd64 ;;
    aarch64|arm64) HOST=arm64 ;;
    *) echo "unsupported test host" >&2; exit 1 ;;
  esac
fi
case "$HOST" in
  amd64) OTHER=arm64 ;;
  arm64) OTHER=amd64 ;;
  *) echo "unsupported test host $HOST" >&2; exit 1 ;;
esac

fail() {
  printf 'FAIL %s\n' "$1" >&2
  if [ -n "${2:-}" ] && [ -f "$2" ]; then
    printf '%s\n' '--- output ---' >&2
    cat "$2" >&2
  fi
  exit 1
}

expect_fail() {
  desc=$1
  needle=$2
  log=$3
  shift 3
  set +e
  "$@" >"$log" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    fail "$desc: expected failure" "$log"
  fi
  if ! grep -F -q -- "$needle" "$log"; then
    fail "$desc: missing [$needle]" "$log"
  fi
  printf 'ok %s\n' "$desc"
}

expect_ok() {
  desc=$1
  log=$2
  shift 2
  set +e
  "$@" >"$log" 2>&1
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    fail "$desc: exit $rc" "$log"
  fi
  printf 'ok %s\n' "$desc"
}

assert_https_curl() {
  log=$1
  [ -f "$log" ] || return 0
  [ -s "$log" ] || return 0
  while IFS= read -r line; do
    case "$line" in
      *--proto*'=https'*--proto-redir*'=https'*) ;;
      *) fail "curl invocation is not locked to HTTPS: $line" ;;
    esac
  done < "$log"
}

write_fake_curl() {
  dest=$1
  cat > "$dest" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$CURL_LOG"
dest=
url=
prev=
for arg in "$@"; do
  if [ "$prev" = "url" ]; then
    url=$arg
    prev=
    continue
  fi
  if [ -n "$prev" ]; then
    if [ "$prev" = "-o" ]; then
      dest=$arg
    fi
    prev=
    continue
  fi
  case "$arg" in
    --)
      prev=url
      ;;
    -o|-w|-H|--connect-timeout|--max-time|--max-redirs|--proto|--proto-redir)
      prev=$arg
      ;;
    -*)
      ;;
    *)
      url=$arg
      ;;
  esac
done
case "$url" in
  *api.github.com*)
    if [ "${CURL_MODE:-404}" = "404" ]; then
      printf '%s\n' '{"message":"Not Found"}' > "$dest"
      printf '404'
      exit 0
    fi
    if [ "${CURL_MODE:-}" = "ratelimit" ]; then
      printf '%s\n' '{"message":"API rate limit exceeded"}' > "$dest"
      printf '403'
      exit 0
    fi
    cp "$CURL_FIXTURE/release.json" "$dest"
    printf '200'
    exit 0
    ;;
esac
base=${url##*/}
src=$CURL_FIXTURE/$base
if [ ! -f "$src" ]; then
  printf 'missing %s\n' "$url" >> "$CURL_LOG"
  printf '404'
  exit 0
fi
cp "$src" "$dest"
printf '200'
EOF
  chmod 755 "$dest"
}

write_fake_dpkg() {
  dest=$1
  cat > "$dest" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$DPKG_LOG"
case "$1" in
  --print-architecture)
    printf '%s\n' "$HOST_ARCH"
    exit 0
    ;;
  -s)
    if [ "$2" = "nodejs" ]; then
      exit 1
    fi
    printf '%s\n' "Package: $2" "Status: install ok installed"
    exit 0
    ;;
  -i)
    exit 0
    ;;
esac
exit 0
EOF
  chmod 755 "$dest"
}

write_fake_node() {
  dest=$1
  major=$2
  ver=$3
  cat > "$dest" <<EOF
#!/bin/sh
case "\$1" in
  -v) printf '%s\n' '$ver' ;;
  -p) printf '%s\n' '$major' ;;
  *) printf 'unexpected node %s\n' "\$*" >&2; exit 1 ;;
esac
EOF
  chmod 755 "$dest"
}

build_fake_release() {
  fix=$1
  ver=$2
  arch=$3
  scheme=$4
  mkdir -p "$fix"
  printf 'server %s\n' "$ver" > "$fix/cotfea-server_${ver}_${arch}.deb"
  printf 'client %s\n' "$ver" > "$fix/cotfea-client_${ver}_${arch}.deb"
  printf 'server-tar %s\n' "$ver" > "$fix/cotfea-server_${ver}_${arch}.tar.gz"
  printf 'client-tar %s\n' "$ver" > "$fix/cotfea-client_${ver}_${arch}.tar.gz"
  (
    cd "$fix"
    sha256sum \
      "cotfea-server_${ver}_${arch}.deb" \
      "cotfea-client_${ver}_${arch}.deb" \
      "cotfea-server_${ver}_${arch}.tar.gz" \
      "cotfea-client_${ver}_${arch}.tar.gz" > SHA256SUMS
  )
  node -e '
    const fs = require("fs");
    const path = require("path");
    const dir = process.argv[1];
    const scheme = process.argv[2];
    const ver = process.argv[3];
    const names = fs.readdirSync(dir).filter((name) => name !== "release.json");
    const assets = names.map((name) => ({
      name,
      browser_download_url: scheme + "://github.com/AgentsRepos/CotfeaOS/releases/download/v" + ver + "/" + name,
    }));
    fs.writeFileSync(path.join(dir, "release.json"), JSON.stringify({
      tag_name: "v" + ver,
      assets,
    }));
  ' "$fix" "$scheme" "$ver"
}

make_server_tar() {
  dest=$1
  root=$(mktemp -d)
  mkdir -p "$root/usr/lib/cotfea-server" "$root/usr/bin" "$root/usr/lib/systemd/user"
  printf 'server\n' > "$root/usr/lib/cotfea-server/server.mjs"
  printf '#!/bin/sh\n' > "$root/usr/bin/cotfea-service"
  chmod 755 "$root/usr/bin/cotfea-service"
  cp "$root/usr/bin/cotfea-service" "$root/usr/lib/cotfea-server/cotfea-service"
  chmod 755 "$root/usr/lib/cotfea-server/cotfea-service"
  printf '{}\n' > "$root/usr/lib/cotfea-server/config.example.json"
  printf '# resolver\n' > "$root/usr/lib/cotfea-server/resolve-node.sh"
  printf '[Service]\n' > "$root/usr/lib/systemd/user/cotfea-server.service"
  tar -czf "$dest" -C "$root" --owner=0 --group=0 .
  rm -rf "$root"
}

make_client_tar() {
  dest=$1
  root=$(mktemp -d)
  mkdir -p "$root/usr/lib/cotfea-client" "$root/usr/share/cotfea-client" \
    "$root/usr/bin" "$root/usr/lib/systemd/user"
  printf 'serve\n' > "$root/usr/lib/cotfea-client/serve.mjs"
  printf '<html></html>\n' > "$root/usr/share/cotfea-client/index.html"
  printf '#!/bin/sh\n' > "$root/usr/lib/cotfea-client/cotfea-service"
  chmod 755 "$root/usr/lib/cotfea-client/cotfea-service"
  printf '# resolver\n' > "$root/usr/lib/cotfea-client/resolve-node.sh"
  printf '[Service]\n' > "$root/usr/lib/systemd/user/cotfea-client.service"
  tar -czf "$dest" -C "$root" --owner=0 --group=0 .
  rm -rf "$root"
}

path_without_dpkg() {
  b=$1
  for cmd in tar gzip sha256sum awk sed grep find sort tail mktemp uname id node \
    cp mv mkdir rm cat chmod chown python3 basename dirname head tr cmp; do
    p=$(command -v "$cmd" 2>/dev/null) || continue
    ln -s "$p" "$b/$cmd"
  done
}

/bin/sh -n "$INSTALL"
bash -n "$INSTALL"
dash -n "$INSTALL"
printf 'ok syntax\n'

# Debian 12 mawk ignores {n} interval syntax, so SHA256 checks must use length().
if grep -F '{64}' "$INSTALL" >/dev/null 2>&1; then
  fail "install.sh uses {64} in a regex; Debian 12 mawk will not match SHA256SUMS"
fi
printf 'ok sha256 awk is mawk-safe\n'

if grep -nE 'node -e|node -p|require_node|command -v node' "$INSTALL" >/dev/null 2>&1; then
  fail "install.sh still invokes node"
fi
printf 'ok install.sh does not invoke node\n'

grep -q -- '--owner=0' "$ROOT/scripts/build.mjs" || fail "build.mjs must store tarball owner 0"
grep -q -- '--group=0' "$ROOT/scripts/build.mjs" || fail "build.mjs must store tarball group 0"
printf 'ok tarball owner flags\n'

help_log=$WORKDIR/help.txt
expect_ok "help" "$help_log" /bin/sh "$INSTALL" --help
grep -F -q -- '--local' "$help_log" || fail "help missing --local" "$help_log"
grep -F -q -- 'SHA256SUMS' "$help_log" || fail "help missing SHA256SUMS" "$help_log"
grep -F -q -- 'not enabled' "$help_log" || fail "help missing systemd note" "$help_log"
grep -F -q -- 'not required for this' "$help_log" || fail "help still requires Node.js to install" "$help_log"
grep -F -q -- 'sh -s -- server' "$help_log" || fail "help missing server selector" "$help_log"
grep -F -q -- 'sh -s -- client' "$help_log" || fail "help missing client selector" "$help_log"
grep -F -q -- '0.0.0.0:8080' "$help_log" || fail "help missing client listen address" "$help_log"
grep -F -q -- '127.0.0.1:8081' "$help_log" || fail "help missing server listen address" "$help_log"
grep -F -q -- '--local server' "$help_log" || fail "help missing directory named server" "$help_log"
grep -F -q -- '--print-latest' "$help_log" || fail "help missing --print-latest" "$help_log"

empty=$WORKDIR/empty
mkdir -p "$empty"
expect_fail "unknown argument" "unknown argument" "$WORKDIR/unknown.txt" \
  /bin/sh "$INSTALL" --not-a-flag
(
  cd "$empty"
  expect_fail "bad arch" "unsupported architecture" "$WORKDIR/bad-arch.txt" \
    /bin/sh "$INSTALL" --local "$empty" --arch i386
  expect_fail "cross arch" "refusing to install" "$WORKDIR/cross.txt" \
    /bin/sh "$INSTALL" --local "$empty" --arch "$OTHER"
  expect_fail "missing dir" "does not exist" "$WORKDIR/missing-dir.txt" \
    /bin/sh "$INSTALL" --local "$WORKDIR/no-such-dir"
)

nosums=$WORKDIR/nosums
mkdir -p "$nosums"
expect_fail "missing SHA256SUMS" "without SHA256SUMS" "$WORKDIR/nosums.txt" \
  /bin/sh "$INSTALL" --local "$nosums" --arch "$HOST"

pair=$WORKDIR/pair
mkdir -p "$pair"
printf 'not a real deb\n' > "$pair/cotfea-server_0.1.0_${HOST}.deb"
printf 'not a real deb\n' > "$pair/cotfea-client_0.1.0_${HOST}.deb"
(
  cd "$pair"
  sha256sum "cotfea-client_0.1.0_${HOST}.deb" > SHA256SUMS
)
printf '%s\n' "0000000000000000000000000000000000000000000000000000000000000000  cotfea-server_0.1.0_${HOST}.deb" >> "$pair/SHA256SUMS"
stub=$WORKDIR/stubbin
mkdir -p "$stub"
write_fake_dpkg "$stub/dpkg"
: > "$WORKDIR/dpkg-mismatch.log"
expect_fail "checksum mismatch" "checksum mismatch" "$WORKDIR/mismatch.txt" \
  env PATH="$stub:$ORIG_PATH" DPKG_LOG="$WORKDIR/dpkg-mismatch.log" HOST_ARCH="$HOST" \
  /bin/sh "$INSTALL" "$pair" "$HOST"
if grep -F -q -- '-i ' "$WORKDIR/dpkg-mismatch.log"; then
  fail "checksum mismatch invoked dpkg -i" "$WORKDIR/mismatch.txt"
fi

listed=$WORKDIR/listed
mkdir -p "$listed"
cp "$pair/cotfea-server_0.1.0_${HOST}.deb" "$listed/"
cp "$pair/cotfea-client_0.1.0_${HOST}.deb" "$listed/"
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  other.txt\n' > "$listed/SHA256SUMS"
expect_fail "checksum not listed" "has no entry" "$WORKDIR/nolist.txt" \
  /bin/sh "$INSTALL" --local "$listed" --arch "$HOST"

mismatch_ver=$WORKDIR/mismatch-ver
mkdir -p "$mismatch_ver"
printf 's\n' > "$mismatch_ver/cotfea-server_0.2.0_${HOST}.deb"
printf 'c\n' > "$mismatch_ver/cotfea-client_0.9.0_${HOST}.deb"
(
  cd "$mismatch_ver"
  sha256sum "cotfea-server_0.2.0_${HOST}.deb" "cotfea-client_0.9.0_${HOST}.deb" > SHA256SUMS
)
expect_fail "version mismatch" "does not match" "$WORKDIR/ver.txt" \
  /bin/sh "$INSTALL" --local "$mismatch_ver" --arch "$HOST"

good=$WORKDIR/good
mkdir -p "$good"
printf 'server-new\n' > "$good/cotfea-server_0.2.0_${HOST}.deb"
printf 'server-old\n' > "$good/cotfea-server_0.1.0_${HOST}.deb"
printf 'client-new\n' > "$good/cotfea-client_0.2.0_${HOST}.deb"
printf 'client-old\n' > "$good/cotfea-client_0.1.0_${HOST}.deb"
(
  cd "$good"
  sha256sum cotfea-server_*.deb cotfea-client_*.deb > SHA256SUMS.plain
)
# Asterisk form, same hashes. Latest version must be the one that is verified.
awk '{ print $1 " *" $2 }' "$good/SHA256SUMS.plain" > "$good/SHA256SUMS"
: > "$WORKDIR/dpkg-good.log"
expect_fail "local debs stop before install" "root is required" "$WORKDIR/good.txt" \
  env PATH="$stub:$ORIG_PATH" DPKG_LOG="$WORKDIR/dpkg-good.log" HOST_ARCH="$HOST" \
  bash "$INSTALL" "$good" "$HOST"
grep -F -q "verified cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/good.txt" || fail "did not pick latest server deb" "$WORKDIR/good.txt"
grep -F -q "verified cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/good.txt" || fail "did not pick latest client deb" "$WORKDIR/good.txt"
grep -F -q "127.0.0.1:8080" "$WORKDIR/good.txt" || fail "missing setup order" "$WORKDIR/good.txt"
grep -F -q "does not enable or start" "$WORKDIR/good.txt" || fail "missing stopped-units note" "$WORKDIR/good.txt"
if grep -F -q -- '-i ' "$WORKDIR/dpkg-good.log"; then
  fail "non-root local install invoked dpkg -i" "$WORKDIR/good.txt"
fi

: > "$WORKDIR/dpkg-nonode.log"
expect_fail "install does not need node" "root is required" "$WORKDIR/nonode.txt" \
  env PATH="$stub:/usr/bin:/bin" DPKG_LOG="$WORKDIR/dpkg-nonode.log" HOST_ARCH="$HOST" \
  /bin/sh "$INSTALL" --local "$good" --arch "$HOST"
if grep -F -q "Node.js >= 18 is not installed" "$WORKDIR/nonode.txt"; then
  fail "missing node blocked installation" "$WORKDIR/nonode.txt"
fi
if grep -F -q -- '-i ' "$WORKDIR/dpkg-nonode.log"; then
  fail "missing node invoked dpkg -i" "$WORKDIR/nonode.txt"
fi

nodebin=$WORKDIR/nodebin
mkdir -p "$nodebin"
write_fake_node "$nodebin/node" 12 v12.22.9
ln -s "$stub/dpkg" "$nodebin/dpkg"
: > "$WORKDIR/dpkg-oldnode.log"
expect_fail "old node does not block install" "root is required" "$WORKDIR/oldnode.txt" \
  env PATH="$nodebin:/usr/bin:/bin" DPKG_LOG="$WORKDIR/dpkg-oldnode.log" HOST_ARCH="$HOST" \
  /bin/sh "$INSTALL" --local "$good" --arch "$HOST"
if grep -F -q "older than 18" "$WORKDIR/oldnode.txt"; then
  fail "old node on PATH blocked installation" "$WORKDIR/oldnode.txt"
fi
if grep -F -q -- '-i ' "$WORKDIR/dpkg-oldnode.log"; then
  fail "old node invoked dpkg -i" "$WORKDIR/oldnode.txt"
fi

impl=$WORKDIR/implicit
mkdir -p "$impl/dist"
cp "$good/cotfea-server_0.2.0_${HOST}.deb" "$impl/dist/"
cp "$good/cotfea-client_0.2.0_${HOST}.deb" "$impl/dist/"
(
  cd "$impl/dist"
  sha256sum "cotfea-server_0.2.0_${HOST}.deb" "cotfea-client_0.2.0_${HOST}.deb" > SHA256SUMS
)
curlbin=$WORKDIR/curlbin
mkdir -p "$curlbin"
write_fake_curl "$curlbin/curl"
: > "$WORKDIR/curl-implicit.log"
expect_fail "implicit ./dist" "not contacting GitHub" "$WORKDIR/implicit.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-implicit.log" CURL_MODE=404 \
  /bin/sh -c "cd '$impl' && exec /bin/sh '$INSTALL'"
grep -F -q "using ./dist" "$WORKDIR/implicit.txt" || fail "implicit dist not announced" "$WORKDIR/implicit.txt"
if [ -s "$WORKDIR/curl-implicit.log" ]; then
  fail "implicit ./dist contacted GitHub" "$WORKDIR/implicit.txt"
fi

blank=$WORKDIR/blankdist
mkdir -p "$blank/dist"
: > "$WORKDIR/curl-blank.log"
expect_fail "empty ./dist stays local" "without SHA256SUMS" "$WORKDIR/blank.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-blank.log" CURL_MODE=404 \
  /bin/sh -c "cd '$blank' && exec /bin/sh '$INSTALL'"
if [ -s "$WORKDIR/curl-blank.log" ]; then
  fail "empty ./dist contacted GitHub" "$WORKDIR/blank.txt"
fi

online_fix=$WORKDIR/online-fix
build_fake_release "$online_fix" 0.1.0 "$HOST" https
: > "$WORKDIR/curl-404.log"
expect_fail "no release" "no published GitHub Release" "$WORKDIR/no-release.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-404.log" CURL_MODE=404 \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3"' sh "$empty" "$INSTALL" "$HOST"
if grep -F -q 'curl: (22)' "$WORKDIR/no-release.txt"; then
  fail "no-release path printed a curl 404" "$WORKDIR/no-release.txt"
fi
grep -F -q "sudo ./install.sh --local ./dist" "$WORKDIR/no-release.txt" || fail "no-release path missing local build hint" "$WORKDIR/no-release.txt"
assert_https_curl "$WORKDIR/curl-404.log"

: > "$WORKDIR/curl-print.log"
print_out=$(env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-print.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --print-latest' sh "$impl" "$INSTALL")
[ "$print_out" = "v0.1.0" ] || fail "print-latest printed [$print_out]" 
print_calls=$(wc -l < "$WORKDIR/curl-print.log" | tr -d ' ')
if [ "$print_calls" -ne 1 ]; then
  fail "print-latest made $print_calls curl calls"
fi
grep -F -q 'api.github.com' "$WORKDIR/curl-print.log" || fail "print-latest did not read the release API"
if grep -F -q 'SHA256SUMS' "$WORKDIR/curl-print.log"; then
  fail "print-latest downloaded release files"
fi
assert_https_curl "$WORKDIR/curl-print.log"
printf 'ok print-latest prints the tag without installing\n'

expect_fail "print-latest no release" "no published GitHub Release" "$WORKDIR/print-404.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-print-404.log" CURL_MODE=404 \
  /bin/sh "$INSTALL" --print-latest
expect_fail "print-latest rejects extra arguments" "takes no other arguments" "$WORKDIR/print-extra.txt" \
  /bin/sh "$INSTALL" --print-latest server

: > "$WORKDIR/curl-http.log"
http_fix=$WORKDIR/http-fix
build_fake_release "$http_fix" 0.1.0 "$HOST" http
expect_fail "reject http asset" "refusing non-HTTPS" "$WORKDIR/http.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-http.log" CURL_MODE=ok CURL_FIXTURE="$http_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3"' sh "$empty" "$INSTALL" "$HOST"
http_calls=$(wc -l < "$WORKDIR/curl-http.log" | tr -d ' ')
if [ "$http_calls" -ne 1 ]; then
  fail "HTTP asset URL was fetched ($http_calls curl calls)" "$WORKDIR/http.txt"
fi
assert_https_curl "$WORKDIR/curl-http.log"

: > "$WORKDIR/curl-rate.log"
expect_fail "rate limit" "rate limit" "$WORKDIR/rate.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-rate.log" CURL_MODE=ratelimit \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online' sh "$empty" "$INSTALL"

online_work=$WORKDIR/online-work
mkdir -p "$online_work"
: > "$WORKDIR/curl-online.log"
expect_fail "online verifies then asks for root" "root is required" "$WORKDIR/online.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-online.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3"' sh "$online_work" "$INSTALL" "$HOST"
grep -F -q "verified cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/online.txt" || fail "server deb not verified" "$WORKDIR/online.txt"
grep -F -q "verified cotfea-client_0.1.0_${HOST}.deb" "$WORKDIR/online.txt" || fail "client deb not verified" "$WORKDIR/online.txt"
if grep -F -q "installed both packages" "$WORKDIR/online.txt"; then
  fail "online install ran dpkg without root" "$WORKDIR/online.txt"
fi
online_calls=$(wc -l < "$WORKDIR/curl-online.log" | tr -d ' ')
if [ "$online_calls" -ne 4 ]; then
  fail "expected 4 HTTPS fetches (API, sums, two debs), got $online_calls" "$WORKDIR/online.txt"
fi
assert_https_curl "$WORKDIR/curl-online.log"

# --- optional GitHub proxy prefix ---
proxy_work=$WORKDIR/proxy-work
mkdir -p "$proxy_work"
: > "$WORKDIR/curl-proxy.log"
expect_fail "proxy rewrites API and asset URLs" "root is required" "$WORKDIR/proxy.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-proxy.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3" server --github-prefix https://proxy.example' sh "$proxy_work" "$INSTALL" "$HOST"
grep -F -q 'https://proxy.example/api.github.com/repos/AgentsRepos/CotfeaOS/releases/latest' "$WORKDIR/curl-proxy.log" || fail "proxy did not rewrite the release API" "$WORKDIR/proxy.txt"
grep -F -q 'https://proxy.example/github.com/AgentsRepos/CotfeaOS/releases/download/v0.1.0/SHA256SUMS' "$WORKDIR/curl-proxy.log" || fail "proxy did not rewrite SHA256SUMS" "$WORKDIR/proxy.txt"
grep -F -q "https://proxy.example/github.com/AgentsRepos/CotfeaOS/releases/download/v0.1.0/cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/curl-proxy.log" || fail "proxy did not rewrite the asset URL" "$WORKDIR/proxy.txt"
if grep -F -q 'https://https://' "$WORKDIR/curl-proxy.log"; then
  fail "proxy prefixed an already https:// URL twice" "$WORKDIR/proxy.txt"
fi
if grep -F -q 'cotfea-client_' "$WORKDIR/curl-proxy.log"; then
  fail "server proxy run fetched the client asset" "$WORKDIR/proxy.txt"
fi
assert_https_curl "$WORKDIR/curl-proxy.log"
printf 'ok proxy rewrites latest-release API and release assets\n'

: > "$WORKDIR/curl-proxy-env.log"
proxy_tag=$(env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-proxy-env.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  COTFEA_GITHUB_PROXY=proxy.example \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --print-latest' sh "$proxy_work" "$INSTALL")
[ "$proxy_tag" = "v0.1.0" ] || fail "proxy env print-latest printed [$proxy_tag]"
grep -F -q 'https://proxy.example/api.github.com/' "$WORKDIR/curl-proxy-env.log" || fail "COTFEA_GITHUB_PROXY was ignored" "$WORKDIR/curl-proxy-env.log"
printf 'ok COTFEA_GITHUB_PROXY rewrites --print-latest\n'

: > "$WORKDIR/curl-proxy-override.log"
override_tag=$(env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-proxy-override.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  COTFEA_GITHUB_PROXY=wrong.example \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --print-latest --github-prefix proxy.example' sh "$proxy_work" "$INSTALL")
[ "$override_tag" = "v0.1.0" ] || fail "proxy override print-latest printed [$override_tag]"
if grep -F -q 'wrong.example' "$WORKDIR/curl-proxy-override.log"; then
  fail "--github-prefix did not override COTFEA_GITHUB_PROXY" "$WORKDIR/proxy.txt"
fi
grep -F -q 'https://proxy.example/api.github.com/' "$WORKDIR/curl-proxy-override.log" || fail "--github-prefix override did not rewrite the API" "$WORKDIR/proxy.txt"
printf 'ok --github-prefix overrides COTFEA_GITHUB_PROXY\n'

: > "$WORKDIR/curl-proxy-equals.log"
equals_tag=$(env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-proxy-equals.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  COTFEA_GITHUB_PROXY=wrong.example \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --print-latest --github-prefix=proxy.example' sh "$proxy_work" "$INSTALL")
[ "$equals_tag" = "v0.1.0" ] || fail "proxy equals print-latest printed [$equals_tag]"
grep -F -q 'https://proxy.example/api.github.com/' "$WORKDIR/curl-proxy-equals.log" || fail "--github-prefix= did not rewrite the API" "$WORKDIR/curl-proxy-equals.log"
if grep -F -q 'wrong.example' "$WORKDIR/curl-proxy-equals.log"; then
  fail "--github-prefix= did not override COTFEA_GITHUB_PROXY" "$WORKDIR/curl-proxy-equals.log"
fi
printf 'ok --github-prefix= rewrites URLs and overrides COTFEA_GITHUB_PROXY\n'

expect_fail "reject http proxy" "must be HTTPS" "$WORKDIR/proxy-http.txt" \
  /bin/sh "$INSTALL" --github-prefix http://proxy.example --print-latest
expect_fail "reject empty proxy" "--github-prefix must be a host" "$WORKDIR/proxy-empty.txt" \
  /bin/sh "$INSTALL" --github-prefix '' --print-latest
expect_fail "reject proxy with shell syntax" "--github-prefix must be a host" "$WORKDIR/proxy-space.txt" \
  /bin/sh "$INSTALL" --github-prefix 'bad host' --print-latest
printf 'ok invalid proxy prefixes are refused\n'

: > "$WORKDIR/curl-proxy-local.log"
expect_fail "proxy does not affect a local install" "root is required" "$WORKDIR/proxy-local.txt" \
  env PATH="$stub:$ORIG_PATH" DPKG_LOG="$WORKDIR/dpkg-proxy-local.log" HOST_ARCH="$HOST" \
  /bin/sh "$INSTALL" --local "$good" --arch "$HOST" --github-prefix proxy.example
if [ -s "$WORKDIR/curl-proxy-local.log" ]; then
  fail "a local install contacted GitHub with --github-prefix" "$WORKDIR/proxy-local.txt"
fi
printf 'ok local install stays offline with --github-prefix\n'

nonodebin=$WORKDIR/nonodebin
mkdir -p "$nonodebin"
path_without_dpkg "$nonodebin"
rm -f "$nonodebin/node"
ln -sfn "$curlbin/curl" "$nonodebin/curl"
ln -sfn "$(command -v dpkg)" "$nonodebin/dpkg"
: > "$WORKDIR/curl-nonode.log"
expect_fail "online release JSON parses without node" "root is required" "$WORKDIR/online-nonode.txt" \
  env PATH="$nonodebin" CURL_LOG="$WORKDIR/curl-nonode.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3"' sh "$online_work" "$INSTALL" "$HOST"
grep -F -q "verified cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/online-nonode.txt" || fail "no-node online path did not verify the server deb" "$WORKDIR/online-nonode.txt"
if grep -F -q "Node.js >= 18 is not installed" "$WORKDIR/online-nonode.txt"; then
  fail "online install required node" "$WORKDIR/online-nonode.txt"
fi

# A cwd file that already matches the release checksum is not downloaded again.
cp "$online_fix/cotfea-server_0.1.0_${HOST}.deb" "$online_work/"
: > "$WORKDIR/curl-reuse.log"
expect_fail "reuse verified local asset" "using local cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/reuse.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-reuse.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3"' sh "$online_work" "$INSTALL" "$HOST"
if grep -F -q "/cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/curl-reuse.log"; then
  fail "matching local deb was downloaded again" "$WORKDIR/reuse.txt"
fi
assert_https_curl "$WORKDIR/curl-reuse.log"

dl=$WORKDIR/download
mkdir -p "$dl"
: > "$WORKDIR/curl-dl.log"
expect_ok "download without root" "$WORKDIR/download.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-dl.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --download --arch "$3"' sh "$dl" "$INSTALL" "$HOST"
(
  cd "$dl"
  sha256sum -c SHA256SUMS
)
for name in \
  "cotfea-server_0.1.0_${HOST}.deb" \
  "cotfea-client_0.1.0_${HOST}.deb" \
  "cotfea-server_0.1.0_${HOST}.tar.gz" \
  "cotfea-client_0.1.0_${HOST}.tar.gz" \
  SHA256SUMS
do
  [ -f "$dl/$name" ] || fail "download did not save $name" "$WORKDIR/download.txt"
done
if grep -F -q "installed both packages" "$WORKDIR/download.txt"; then
  fail "download installed packages" "$WORKDIR/download.txt"
fi
assert_https_curl "$WORKDIR/curl-dl.log"

# --online must ignore ./dist.
online_ignore=$WORKDIR/online-ignore
mkdir -p "$online_ignore/dist"
printf 'local\n' > "$online_ignore/dist/cotfea-server_9.9.9_${HOST}.deb"
printf 'local\n' > "$online_ignore/dist/cotfea-client_9.9.9_${HOST}.deb"
(
  cd "$online_ignore/dist"
  sha256sum "cotfea-server_9.9.9_${HOST}.deb" "cotfea-client_9.9.9_${HOST}.deb" > SHA256SUMS
)
: > "$WORKDIR/curl-ignore.log"
expect_fail "online ignores ./dist" "no published GitHub Release" "$WORKDIR/ignore.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-ignore.log" CURL_MODE=404 \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online' sh "$online_ignore" "$INSTALL"
if grep -F -q "using ./dist" "$WORKDIR/ignore.txt"; then
  fail "--online used ./dist" "$WORKDIR/ignore.txt"
fi

# Tarball fallback: no dpkg, valid trees, stop before writing to /.
if [ -e /usr/lib/cotfea-server/server.mjs ] || [ -e /usr/bin/cotfea-service ]; then
  fail "test host already has CotfeaOS files; refusing to continue"
fi
tar_dir=$WORKDIR/tars
mkdir -p "$tar_dir"
make_server_tar "$tar_dir/cotfea-server_0.1.0_${HOST}.tar.gz"
make_client_tar "$tar_dir/cotfea-client_0.1.0_${HOST}.tar.gz"
(
  cd "$tar_dir"
  sha256sum "cotfea-server_0.1.0_${HOST}.tar.gz" "cotfea-client_0.1.0_${HOST}.tar.gz" > SHA256SUMS
)
nodpkg=$WORKDIR/nodpkg
mkdir -p "$nodpkg"
path_without_dpkg "$nodpkg"
expect_fail "tarball fallback asks for root" "root is required" "$WORKDIR/tar.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$tar_dir" --arch "$HOST"
grep -F -q "dpkg is not available" "$WORKDIR/tar.txt" || fail "tarball path did not explain dpkg" "$WORKDIR/tar.txt"
grep -F -q "verified cotfea-server_0.1.0_${HOST}.tar.gz" "$WORKDIR/tar.txt" || fail "server tar not verified" "$WORKDIR/tar.txt"
grep -F -q "verified cotfea-client_0.1.0_${HOST}.tar.gz" "$WORKDIR/tar.txt" || fail "client tar not verified" "$WORKDIR/tar.txt"
if [ -e /usr/lib/cotfea-server/server.mjs ] || [ -e /usr/bin/cotfea-service ]; then
  fail "tarball fallback wrote to / without root"
fi

bad_dir=$WORKDIR/badtar
mkdir -p "$bad_dir"
python3 - "$bad_dir/cotfea-server_0.1.0_${HOST}.tar.gz" <<'PY'
import io, sys, tarfile
dest = sys.argv[1]
with tarfile.open(dest, "w:gz") as tar:
    payload = b"pwn"
    info = tarfile.TarInfo("../escaped")
    info.size = len(payload)
    tar.addfile(info, io.BytesIO(payload))
PY
cp "$tar_dir/cotfea-client_0.1.0_${HOST}.tar.gz" "$bad_dir/"
(
  cd "$bad_dir"
  sha256sum "cotfea-server_0.1.0_${HOST}.tar.gz" "cotfea-client_0.1.0_${HOST}.tar.gz" > SHA256SUMS
)
expect_fail "reject dotdot archive" "refusing archive path with .." "$WORKDIR/dotdot.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$bad_dir" --arch "$HOST"
if [ -e "$WORKDIR/escaped" ] || [ -e /tmp/escaped ]; then
  fail "dotdot archive escaped the temp directory"
fi

link_dir=$WORKDIR/linktar
mkdir -p "$link_dir"
python3 - "$link_dir/cotfea-server_0.1.0_${HOST}.tar.gz" <<'PY'
import sys, tarfile
dest = sys.argv[1]
with tarfile.open(dest, "w:gz") as tar:
    info = tarfile.TarInfo("usr/bin/cotfea-service")
    info.type = tarfile.SYMTYPE
    info.linkname = "/tmp/cotfea-install-should-not-exist"
    tar.addfile(info)
PY
cp "$tar_dir/cotfea-client_0.1.0_${HOST}.tar.gz" "$link_dir/"
(
  cd "$link_dir"
  sha256sum "cotfea-server_0.1.0_${HOST}.tar.gz" "cotfea-client_0.1.0_${HOST}.tar.gz" > SHA256SUMS
)
expect_fail "reject symlink archive" "refusing symlink" "$WORKDIR/symlink.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$link_dir" --arch "$HOST"
if [ -e /tmp/cotfea-install-should-not-exist ] || [ -L /usr/bin/cotfea-service ]; then
  fail "symlink archive was materialized"
fi

if ! sudo -n true; then
  fail "passwordless sudo is required to prove dpkg -i is invoked without installing"
fi
sysbin=$WORKDIR/sysbin
mkdir -p "$sysbin"
write_fake_dpkg "$sysbin/dpkg"
cat > "$sysbin/systemctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
exit 99
EOF
cat > "$sysbin/apt-get" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$APT_LOG"
exit 99
EOF
cat > "$sysbin/loginctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$LOGINCTL_LOG"
exit 99
EOF
chmod 755 "$sysbin/systemctl" "$sysbin/apt-get" "$sysbin/loginctl"
: > "$WORKDIR/dpkg-sudo.log"
: > "$WORKDIR/systemctl-sudo.log"
: > "$WORKDIR/apt-sudo.log"
: > "$WORKDIR/loginctl-sudo.log"
expect_ok "stub dpkg install does not start systemd" "$WORKDIR/sudo.txt" \
  sudo -n env PATH="$sysbin:$ORIG_PATH" \
    DPKG_LOG="$WORKDIR/dpkg-sudo.log" \
    SYSTEMCTL_LOG="$WORKDIR/systemctl-sudo.log" \
    APT_LOG="$WORKDIR/apt-sudo.log" \
    LOGINCTL_LOG="$WORKDIR/loginctl-sudo.log" \
    HOST_ARCH="$HOST" \
    /bin/sh "$INSTALL" --local "$good" --arch "$HOST"
grep -F -q "installed both packages with dpkg" "$WORKDIR/sudo.txt" || fail "dpkg success text missing" "$WORKDIR/sudo.txt"
grep -F -q "does not enable or start" "$WORKDIR/sudo.txt" || fail "sudo install missing stopped-units note" "$WORKDIR/sudo.txt"
grep -F -q "cotfea-service enable --now server" "$WORKDIR/sudo.txt" || fail "install instructions missing enable server" "$WORKDIR/sudo.txt"
grep -F -q "cotfea-service enable --now client" "$WORKDIR/sudo.txt" || fail "install instructions missing enable client" "$WORKDIR/sudo.txt"
if grep -E -q 'enable --now server client|enable --now client server|cotfea-server.service cotfea-client.service' "$WORKDIR/sudo.txt"; then
  fail "install instructions operate on both services in one command" "$WORKDIR/sudo.txt"
fi
grep -F -q "enable-linger" "$WORKDIR/sudo.txt" || fail "install instructions missing linger note" "$WORKDIR/sudo.txt"
grep -F -q "does not enable linger" "$WORKDIR/sudo.txt" || fail "install instructions missing the no-linger promise" "$WORKDIR/sudo.txt"
if grep -E -q '^[[:space:]]*sudo systemctl' "$WORKDIR/sudo.txt"; then
  fail "install instructions still start a system unit with sudo" "$WORKDIR/sudo.txt"
fi
grep -F -q -- "-i " "$WORKDIR/dpkg-sudo.log" || fail "dpkg -i was not invoked" "$WORKDIR/sudo.txt"
grep -F -q "cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/dpkg-sudo.log" || fail "server deb not passed to dpkg" "$WORKDIR/sudo.txt"
grep -F -q "cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/dpkg-sudo.log" || fail "client deb not passed to dpkg" "$WORKDIR/sudo.txt"
if [ -s "$WORKDIR/systemctl-sudo.log" ]; then
  fail "install invoked systemctl" "$WORKDIR/sudo.txt"
fi
if [ -s "$WORKDIR/loginctl-sudo.log" ]; then
  fail "install invoked loginctl" "$WORKDIR/sudo.txt"
fi
if [ -s "$WORKDIR/apt-sudo.log" ]; then
  fail "successful dpkg still called apt-get" "$WORKDIR/sudo.txt"
fi

live=$WORKDIR/live
mkdir -p "$live"
live_log=$WORKDIR/live.txt
set +e
timeout 90 env PATH="$ORIG_PATH" /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online' sh "$live" "$INSTALL" >"$live_log" 2>&1
live_rc=$?
set -e
if [ "$live_rc" -eq 124 ]; then
  fail "live GitHub API call hung" "$live_log"
fi
if [ "$live_rc" -eq 0 ]; then
  fail "live install exited 0 without root" "$live_log"
fi
if grep -F -q 'curl: (22)' "$live_log"; then
  fail "live call printed a curl HTTP error" "$live_log"
fi
# --- package selector: server, client, or both (the default) ---

only_server=$WORKDIR/only-server
mkdir -p "$only_server"
cp "$good/cotfea-server_0.2.0_${HOST}.deb" "$only_server/"
(
  cd "$only_server"
  sha256sum "cotfea-server_0.2.0_${HOST}.deb" > SHA256SUMS
)
expect_fail "local server only does not need client" "root is required" "$WORKDIR/only-server.txt" \
  /bin/sh "$INSTALL" --local "$only_server" --arch "$HOST" server
grep -F -q "verified cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/only-server.txt" || fail "server-only did not verify server" "$WORKDIR/only-server.txt"
if grep -F -q "verified cotfea-client" "$WORKDIR/only-server.txt"; then
  fail "server-only verified a client package" "$WORKDIR/only-server.txt"
fi
grep -F -q "127.0.0.1:8081" "$WORKDIR/only-server.txt" || fail "server-only missing server address" "$WORKDIR/only-server.txt"
grep -F -q "0.0.0.0:8080" "$WORKDIR/only-server.txt" || fail "server-only missing client listen address" "$WORKDIR/only-server.txt"
grep -F -q "does not enable or start" "$WORKDIR/only-server.txt" || fail "server-only missing stopped-units note" "$WORKDIR/only-server.txt"

expect_fail "local default still needs both debs" "no matching .deb pair" "$WORKDIR/only-server-both.txt" \
  /bin/sh "$INSTALL" --local "$only_server" --arch "$HOST"

only_client=$WORKDIR/only-client
mkdir -p "$only_client"
cp "$good/cotfea-client_0.2.0_${HOST}.deb" "$only_client/"
(
  cd "$only_client"
  sha256sum "cotfea-client_0.2.0_${HOST}.deb" > SHA256SUMS
)
expect_fail "local client only does not need server" "root is required" "$WORKDIR/only-client.txt" \
  /bin/sh "$INSTALL" --local "$only_client" client --arch "$HOST"
grep -F -q "verified cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/only-client.txt" || fail "client-only did not verify client" "$WORKDIR/only-client.txt"
if grep -F -q "verified cotfea-server" "$WORKDIR/only-client.txt"; then
  fail "client-only verified a server package" "$WORKDIR/only-client.txt"
fi
grep -F -q "0.0.0.0:8080" "$WORKDIR/only-client.txt" || fail "client-only missing listen address" "$WORKDIR/only-client.txt"
grep -F -q "127.0.0.1:8081" "$WORKDIR/only-client.txt" || fail "client-only missing server address" "$WORKDIR/only-client.txt"

expect_fail "version mismatch ignored for server only" "root is required" "$WORKDIR/ver-server.txt" \
  /bin/sh "$INSTALL" --local "$mismatch_ver" --arch "$HOST" --server
grep -F -q "verified cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/ver-server.txt" || fail "server selector did not verify its deb" "$WORKDIR/ver-server.txt"
if grep -F -q "does not match" "$WORKDIR/ver-server.txt"; then
  fail "server-only applied the both-packages version check" "$WORKDIR/ver-server.txt"
fi

expect_fail "version mismatch ignored for client only" "root is required" "$WORKDIR/ver-client.txt" \
  /bin/sh "$INSTALL" --local "$mismatch_ver" --client --arch "$HOST"
grep -F -q "verified cotfea-client_0.9.0_${HOST}.deb" "$WORKDIR/ver-client.txt" || fail "client selector did not verify its deb" "$WORKDIR/ver-client.txt"
if grep -F -q "does not match" "$WORKDIR/ver-client.txt"; then
  fail "client-only applied the both-packages version check" "$WORKDIR/ver-client.txt"
fi

expect_fail "naming both still checks versions" "does not match" "$WORKDIR/ver-both.txt" \
  /bin/sh "$INSTALL" --local "$mismatch_ver" --arch "$HOST" server client

bad_server=$WORKDIR/bad-server-good-client
mkdir -p "$bad_server"
printf 'tampered\n' > "$bad_server/cotfea-server_0.2.0_${HOST}.deb"
cp "$good/cotfea-client_0.2.0_${HOST}.deb" "$bad_server/"
(
  cd "$bad_server"
  sha256sum "cotfea-client_0.2.0_${HOST}.deb" > SHA256SUMS
)
printf '%s\n' "0000000000000000000000000000000000000000000000000000000000000000  cotfea-server_0.2.0_${HOST}.deb" >> "$bad_server/SHA256SUMS"
expect_fail "client selector ignores a bad server checksum" "root is required" "$WORKDIR/bad-server-client.txt" \
  /bin/sh "$INSTALL" --local "$bad_server" --arch "$HOST" client
grep -F -q "verified cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/bad-server-client.txt" || fail "client selector skipped its own checksum" "$WORKDIR/bad-server-client.txt"
if grep -F -q "checksum mismatch" "$WORKDIR/bad-server-client.txt"; then
  fail "client selector checked the server package" "$WORKDIR/bad-server-client.txt"
fi
expect_fail "both packages still reject a bad server checksum" "checksum mismatch" "$WORKDIR/bad-server-both.txt" \
  /bin/sh "$INSTALL" --local "$bad_server" --arch "$HOST"

expect_fail "selector does not skip the cross-arch refusal" "refusing to install" "$WORKDIR/cross-server.txt" \
  /bin/sh "$INSTALL" --local "$good" --arch "$OTHER" server

: > "$WORKDIR/dpkg-node-server.log"
expect_fail "server selector does not require node" "root is required" "$WORKDIR/node-server.txt" \
  env PATH="$stub:/usr/bin:/bin" DPKG_LOG="$WORKDIR/dpkg-node-server.log" HOST_ARCH="$HOST" \
  /bin/sh "$INSTALL" --local "$good" --arch "$HOST" server
if grep -F -q "Node.js >= 18 is not installed" "$WORKDIR/node-server.txt"; then
  fail "server selector required node" "$WORKDIR/node-server.txt"
fi
if grep -F -q -- '-i ' "$WORKDIR/dpkg-node-server.log"; then
  fail "server selector with missing node invoked dpkg -i" "$WORKDIR/node-server.txt"
fi

named=$WORKDIR/literal-server
mkdir -p "$named/server"
cp "$good/cotfea-server_0.2.0_${HOST}.deb" "$named/server/"
cp "$good/cotfea-client_0.2.0_${HOST}.deb" "$named/server/"
(
  cd "$named/server"
  sha256sum "cotfea-server_0.2.0_${HOST}.deb" "cotfea-client_0.2.0_${HOST}.deb" > SHA256SUMS
)
: > "$WORKDIR/curl-literal.log"
expect_fail "bare server is not a directory" "no published GitHub Release" "$WORKDIR/bare-server.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-literal.log" CURL_MODE=404 \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" server' sh "$named" "$INSTALL"
if grep -F -q "using server" "$WORKDIR/bare-server.txt"; then
  fail "bare server was used as a directory" "$WORKDIR/bare-server.txt"
fi
if grep -F -q "verified cotfea-server" "$WORKDIR/bare-server.txt"; then
  fail "bare server installed the directory named server" "$WORKDIR/bare-server.txt"
fi
: > "$WORKDIR/curl-local-named.log"
expect_fail "--local server is that directory" "root is required" "$WORKDIR/local-named.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-local-named.log" CURL_MODE=404 \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --local server --arch "$3"' sh "$named" "$INSTALL" "$HOST"
grep -F -q "using server" "$WORKDIR/local-named.txt" || fail "--local server did not use the directory" "$WORKDIR/local-named.txt"
grep -F -q "verified cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/local-named.txt" || fail "--local server did not verify server" "$WORKDIR/local-named.txt"
grep -F -q "verified cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/local-named.txt" || fail "--local server did not install both by default" "$WORKDIR/local-named.txt"
if [ -s "$WORKDIR/curl-local-named.log" ]; then
  fail "--local server contacted GitHub" "$WORKDIR/local-named.txt"
fi

client_in_server=$WORKDIR/client-in-server
mkdir -p "$client_in_server/server"
cp "$good/cotfea-client_0.2.0_${HOST}.deb" "$client_in_server/server/"
(
  cd "$client_in_server/server"
  sha256sum "cotfea-client_0.2.0_${HOST}.deb" > SHA256SUMS
)
expect_fail "--local server client installs client from that directory" "root is required" "$WORKDIR/local-server-client.txt" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --local server client --arch "$3"' sh "$client_in_server" "$INSTALL" "$HOST"
grep -F -q "using server" "$WORKDIR/local-server-client.txt" || fail "--local server client lost the directory" "$WORKDIR/local-server-client.txt"
grep -F -q "verified cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/local-server-client.txt" || fail "--local server client did not verify client" "$WORKDIR/local-server-client.txt"
if grep -F -q "verified cotfea-server" "$WORKDIR/local-server-client.txt"; then
  fail "--local server client also required the server package" "$WORKDIR/local-server-client.txt"
fi

: > "$WORKDIR/curl-impl-server.log"
expect_fail "implicit ./dist with server selector" "not contacting GitHub" "$WORKDIR/impl-server.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-impl-server.log" CURL_MODE=404 \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" server' sh "$impl" "$INSTALL"
grep -F -q "verified cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/impl-server.txt" || fail "implicit dist server selector missed the server deb" "$WORKDIR/impl-server.txt"
if grep -F -q "verified cotfea-client" "$WORKDIR/impl-server.txt"; then
  fail "implicit dist server selector verified the client" "$WORKDIR/impl-server.txt"
fi
if [ -s "$WORKDIR/curl-impl-server.log" ]; then
  fail "implicit dist server selector contacted GitHub" "$WORKDIR/impl-server.txt"
fi

: > "$WORKDIR/curl-online-server.log"
expect_fail "online server verifies only the server deb" "root is required" "$WORKDIR/online-server.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-online-server.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3" server' sh "$empty" "$INSTALL" "$HOST"
grep -F -q "verified cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/online-server.txt" || fail "online server did not verify server" "$WORKDIR/online-server.txt"
if grep -F -q "verified cotfea-client" "$WORKDIR/online-server.txt"; then
  fail "online server verified the client" "$WORKDIR/online-server.txt"
fi
if grep -F -q "cotfea-client_0.1.0_${HOST}.deb" "$WORKDIR/curl-online-server.log"; then
  fail "online server downloaded the client deb" "$WORKDIR/online-server.txt"
fi
online_server_calls=$(wc -l < "$WORKDIR/curl-online-server.log" | tr -d ' ')
if [ "$online_server_calls" -ne 3 ]; then
  fail "expected 3 HTTPS fetches (API, sums, server deb), got $online_server_calls" "$WORKDIR/online-server.txt"
fi
assert_https_curl "$WORKDIR/curl-online-server.log"

: > "$WORKDIR/curl-online-client.log"
expect_fail "online client verifies only the client deb" "root is required" "$WORKDIR/online-client.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-online-client.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --arch "$3" --client --online' sh "$empty" "$INSTALL" "$HOST"
grep -F -q "verified cotfea-client_0.1.0_${HOST}.deb" "$WORKDIR/online-client.txt" || fail "online client did not verify client" "$WORKDIR/online-client.txt"
if grep -F -q "cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/curl-online-client.log"; then
  fail "online client downloaded the server deb" "$WORKDIR/online-client.txt"
fi
online_client_calls=$(wc -l < "$WORKDIR/curl-online-client.log" | tr -d ' ')
if [ "$online_client_calls" -ne 3 ]; then
  fail "expected 3 HTTPS fetches (API, sums, client deb), got $online_client_calls" "$WORKDIR/online-client.txt"
fi
assert_https_curl "$WORKDIR/curl-online-client.log"

: > "$WORKDIR/curl-online-both.log"
expect_fail "server client online is both packages" "root is required" "$WORKDIR/online-both.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-online-both.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3" server client' sh "$empty" "$INSTALL" "$HOST"
grep -F -q "verified cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/online-both.txt" || fail "both selectors missed the server deb" "$WORKDIR/online-both.txt"
grep -F -q "verified cotfea-client_0.1.0_${HOST}.deb" "$WORKDIR/online-both.txt" || fail "both selectors missed the client deb" "$WORKDIR/online-both.txt"
online_both_calls=$(wc -l < "$WORKDIR/curl-online-both.log" | tr -d ' ')
if [ "$online_both_calls" -ne 4 ]; then
  fail "expected 4 HTTPS fetches for both selectors, got $online_both_calls" "$WORKDIR/online-both.txt"
fi

server_only_fix=$WORKDIR/server-only-fix
mkdir -p "$server_only_fix"
cp "$online_fix/cotfea-server_0.1.0_${HOST}.deb" "$server_only_fix/"
cp "$online_fix/cotfea-server_0.1.0_${HOST}.tar.gz" "$server_only_fix/"
(
  cd "$server_only_fix"
  sha256sum cotfea-server_0.1.0_${HOST}.deb cotfea-server_0.1.0_${HOST}.tar.gz > SHA256SUMS
)
node -e '
  const fs = require("fs");
  const path = require("path");
  const dir = process.argv[1];
  const names = fs.readdirSync(dir).filter((name) => name !== "release.json");
  const assets = names.map((name) => ({
    name,
    browser_download_url: "https://example.invalid/" + name,
  }));
  fs.writeFileSync(path.join(dir, "release.json"), JSON.stringify({
    tag_name: "v0.1.0",
    assets,
  }));
' "$server_only_fix"
: > "$WORKDIR/curl-partial.log"
expect_fail "online server does not require the client asset" "root is required" "$WORKDIR/partial-server.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-partial.log" CURL_MODE=ok CURL_FIXTURE="$server_only_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3" server' sh "$empty" "$INSTALL" "$HOST"
grep -F -q "verified cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/partial-server.txt" || fail "partial release server was not verified" "$WORKDIR/partial-server.txt"
assert_https_curl "$WORKDIR/curl-partial.log"
: > "$WORKDIR/curl-partial-both.log"
expect_fail "online both still requires the client asset" "has no" "$WORKDIR/partial-both.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-partial-both.log" CURL_MODE=ok CURL_FIXTURE="$server_only_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online --arch "$3"' sh "$empty" "$INSTALL" "$HOST"
if grep -F -q "cotfea-server_0.1.0_${HOST}.deb" "$WORKDIR/curl-partial-both.log"; then
  fail "missing client asset still downloaded the server deb" "$WORKDIR/partial-both.txt"
fi

: > "$WORKDIR/curl-dl-server.log"
dl_server=$WORKDIR/download-server
mkdir -p "$dl_server"
expect_ok "download server without root" "$WORKDIR/download-server.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-dl-server.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --download server --arch "$3"' sh "$dl_server" "$INSTALL" "$HOST"
[ -f "$dl_server/cotfea-server_0.1.0_${HOST}.deb" ] || fail "download server missed the deb" "$WORKDIR/download-server.txt"
[ -f "$dl_server/cotfea-server_0.1.0_${HOST}.tar.gz" ] || fail "download server missed the tarball" "$WORKDIR/download-server.txt"
[ -f "$dl_server/SHA256SUMS" ] || fail "download server missed SHA256SUMS" "$WORKDIR/download-server.txt"
if [ -f "$dl_server/cotfea-client_0.1.0_${HOST}.deb" ] || [ -f "$dl_server/cotfea-client_0.1.0_${HOST}.tar.gz" ]; then
  fail "download server saved a client file" "$WORKDIR/download-server.txt"
fi
if grep -F -q "cotfea-client_" "$WORKDIR/curl-dl-server.log"; then
  fail "download server fetched a client file" "$WORKDIR/download-server.txt"
fi
(
  cd "$dl_server"
  grep -F 'cotfea-server_' SHA256SUMS > server-sums
  sha256sum -c server-sums
)
dl_server_calls=$(wc -l < "$WORKDIR/curl-dl-server.log" | tr -d ' ')
if [ "$dl_server_calls" -ne 4 ]; then
  fail "expected 4 HTTPS fetches for download server (API, sums, deb, tar), got $dl_server_calls" "$WORKDIR/download-server.txt"
fi
assert_https_curl "$WORKDIR/curl-dl-server.log"
if grep -F -q "installed both packages" "$WORKDIR/download-server.txt" || grep -F -q "installed cotfea-server with dpkg" "$WORKDIR/download-server.txt"; then
  fail "download server installed a package" "$WORKDIR/download-server.txt"
fi

dl_client=$WORKDIR/download-client
mkdir -p "$dl_client"
: > "$WORKDIR/curl-dl-client.log"
expect_ok "download client without root" "$WORKDIR/download-client.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-dl-client.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --arch "$3" --download --client' sh "$dl_client" "$INSTALL" "$HOST"
[ -f "$dl_client/cotfea-client_0.1.0_${HOST}.deb" ] || fail "download client missed the deb" "$WORKDIR/download-client.txt"
[ -f "$dl_client/cotfea-client_0.1.0_${HOST}.tar.gz" ] || fail "download client missed the tarball" "$WORKDIR/download-client.txt"
[ -f "$dl_client/SHA256SUMS" ] || fail "download client missed SHA256SUMS" "$WORKDIR/download-client.txt"
if [ -f "$dl_client/cotfea-server_0.1.0_${HOST}.deb" ] || [ -f "$dl_client/cotfea-server_0.1.0_${HOST}.tar.gz" ]; then
  fail "download client saved a server file" "$WORKDIR/download-client.txt"
fi
(
  cd "$dl_client"
  grep -F 'cotfea-client_' SHA256SUMS > client-sums
  sha256sum -c client-sums
)
assert_https_curl "$WORKDIR/curl-dl-client.log"

dl_repeat=$WORKDIR/download-repeat
mkdir -p "$dl_repeat"
expect_ok "repeated server selector stays server-only" "$WORKDIR/download-repeat.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-dl-repeat.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --download server server --arch "$3"' sh "$dl_repeat" "$INSTALL" "$HOST"
if [ -f "$dl_repeat/cotfea-client_0.1.0_${HOST}.deb" ]; then
  fail "repeated server selector saved the client deb" "$WORKDIR/download-repeat.txt"
fi

dl_both=$WORKDIR/download-both-names
mkdir -p "$dl_both"
expect_ok "download server client saves both" "$WORKDIR/download-both.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-dl-both.log" CURL_MODE=ok CURL_FIXTURE="$online_fix" \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --download --arch "$3" server client' sh "$dl_both" "$INSTALL" "$HOST"
for name in \
  "cotfea-server_0.1.0_${HOST}.deb" \
  "cotfea-client_0.1.0_${HOST}.deb" \
  "cotfea-server_0.1.0_${HOST}.tar.gz" \
  "cotfea-client_0.1.0_${HOST}.tar.gz" \
  SHA256SUMS
do
  [ -f "$dl_both/$name" ] || fail "download server client did not save $name" "$WORKDIR/download-both.txt"
done
(
  cd "$dl_both"
  sha256sum -c SHA256SUMS
)

: > "$WORKDIR/curl-online-ignore-client.log"
expect_fail "online client ignores ./dist" "no published GitHub Release" "$WORKDIR/ignore-client.txt" \
  env PATH="$curlbin:$ORIG_PATH" CURL_LOG="$WORKDIR/curl-online-ignore-client.log" CURL_MODE=404 \
  /bin/sh -c 'cd "$1" && exec /bin/sh "$2" --online client' sh "$online_ignore" "$INSTALL"
if grep -F -q "using ./dist" "$WORKDIR/ignore-client.txt"; then
  fail "--online client used ./dist" "$WORKDIR/ignore-client.txt"
fi

server_tar_only=$WORKDIR/server-tar-only
mkdir -p "$server_tar_only"
cp "$tar_dir/cotfea-server_0.1.0_${HOST}.tar.gz" "$server_tar_only/"
(
  cd "$server_tar_only"
  sha256sum "cotfea-server_0.1.0_${HOST}.tar.gz" > SHA256SUMS
)
expect_fail "tarball server only does not need the client archive" "root is required" "$WORKDIR/tar-server.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$server_tar_only" --arch "$HOST" server
grep -F -q "dpkg is not available" "$WORKDIR/tar-server.txt" || fail "server tarball path did not explain dpkg" "$WORKDIR/tar-server.txt"
grep -F -q "verified cotfea-server_0.1.0_${HOST}.tar.gz" "$WORKDIR/tar-server.txt" || fail "server tarball was not verified" "$WORKDIR/tar-server.txt"
if grep -F -q "verified cotfea-client" "$WORKDIR/tar-server.txt"; then
  fail "server tarball path verified a client archive" "$WORKDIR/tar-server.txt"
fi
if [ -e /usr/lib/cotfea-server/server.mjs ] || [ -e /usr/bin/cotfea-service ]; then
  fail "server-only tarball wrote to / without root"
fi

expect_fail "tarball default still needs both archives" "no matching .tar.gz pair" "$WORKDIR/tar-server-both.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$server_tar_only" --arch "$HOST"

expect_fail "client selector does not inspect the other archive" "root is required" "$WORKDIR/tar-client-ignore.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$bad_dir" --arch "$HOST" client
if grep -F -q "refusing archive path" "$WORKDIR/tar-client-ignore.txt"; then
  fail "client selector rejected the unselected server archive" "$WORKDIR/tar-client-ignore.txt"
fi
grep -F -q "verified cotfea-client_0.1.0_${HOST}.tar.gz" "$WORKDIR/tar-client-ignore.txt" || fail "client selector skipped its tarball" "$WORKDIR/tar-client-ignore.txt"
if [ -e "$WORKDIR/escaped" ] || [ -e /tmp/escaped ]; then
  fail "unselected archive escaped while selecting client"
fi

expect_fail "server selector still rejects a dotdot archive" "refusing archive path with .." "$WORKDIR/tar-server-dotdot.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$bad_dir" --arch "$HOST" server

expect_fail "server selector still rejects a symlink archive" "refusing symlink" "$WORKDIR/tar-server-link.txt" \
  env PATH="$nodpkg" \
  /bin/sh "$INSTALL" --local "$link_dir" --arch "$HOST" --server

: > "$WORKDIR/dpkg-sudo-server.log"
: > "$WORKDIR/systemctl-sudo-server.log"
: > "$WORKDIR/apt-sudo-server.log"
expect_ok "stub dpkg installs server only and does not start systemd" "$WORKDIR/sudo-server.txt" \
  sudo -n env PATH="$sysbin:$ORIG_PATH" \
    DPKG_LOG="$WORKDIR/dpkg-sudo-server.log" \
    SYSTEMCTL_LOG="$WORKDIR/systemctl-sudo-server.log" \
    APT_LOG="$WORKDIR/apt-sudo-server.log" \
    HOST_ARCH="$HOST" \
    /bin/sh "$INSTALL" --local "$good" --arch "$HOST" server
grep -F -q "installed cotfea-server with dpkg" "$WORKDIR/sudo-server.txt" || fail "server dpkg success text missing" "$WORKDIR/sudo-server.txt"
grep -F -q "does not enable or start" "$WORKDIR/sudo-server.txt" || fail "server install missing stopped-units note" "$WORKDIR/sudo-server.txt"
grep -F -q "127.0.0.1:8081" "$WORKDIR/sudo-server.txt" || fail "server install missing listen address" "$WORKDIR/sudo-server.txt"
grep -F -q "0.0.0.0:8080" "$WORKDIR/sudo-server.txt" || fail "server install missing client listen address" "$WORKDIR/sudo-server.txt"
if grep -F -q "enable --now cotfea-server cotfea-client" "$WORKDIR/sudo-server.txt"; then
  fail "server-only install told the user to start both units" "$WORKDIR/sudo-server.txt"
fi
grep -F -q -- "-i " "$WORKDIR/dpkg-sudo-server.log" || fail "server-only dpkg -i was not invoked" "$WORKDIR/sudo-server.txt"
grep -F -q "cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/dpkg-sudo-server.log" || fail "server deb not passed to dpkg" "$WORKDIR/sudo-server.txt"
if grep -F -q "cotfea-client_" "$WORKDIR/dpkg-sudo-server.log"; then
  fail "server-only dpkg was given the client package" "$WORKDIR/sudo-server.txt"
fi
if [ -s "$WORKDIR/systemctl-sudo-server.log" ]; then
  fail "server-only install invoked systemctl" "$WORKDIR/sudo-server.txt"
fi
if [ -s "$WORKDIR/apt-sudo-server.log" ]; then
  fail "successful server dpkg still called apt-get" "$WORKDIR/sudo-server.txt"
fi

: > "$WORKDIR/dpkg-sudo-client.log"
: > "$WORKDIR/systemctl-sudo-client.log"
: > "$WORKDIR/apt-sudo-client.log"
expect_ok "stub dpkg installs client only and does not start systemd" "$WORKDIR/sudo-client.txt" \
  sudo -n env PATH="$sysbin:$ORIG_PATH" \
    DPKG_LOG="$WORKDIR/dpkg-sudo-client.log" \
    SYSTEMCTL_LOG="$WORKDIR/systemctl-sudo-client.log" \
    APT_LOG="$WORKDIR/apt-sudo-client.log" \
    HOST_ARCH="$HOST" \
    /bin/sh "$INSTALL" --local "$good" --arch "$HOST" client
grep -F -q "installed cotfea-client with dpkg" "$WORKDIR/sudo-client.txt" || fail "client dpkg success text missing" "$WORKDIR/sudo-client.txt"
grep -F -q "does not enable or start" "$WORKDIR/sudo-client.txt" || fail "client install missing stopped-units note" "$WORKDIR/sudo-client.txt"
grep -F -q "0.0.0.0:8080" "$WORKDIR/sudo-client.txt" || fail "client install missing listen address" "$WORKDIR/sudo-client.txt"
grep -F -q "127.0.0.1:8081" "$WORKDIR/sudo-client.txt" || fail "client install missing server address" "$WORKDIR/sudo-client.txt"
if grep -F -q "enable --now cotfea-server cotfea-client" "$WORKDIR/sudo-client.txt"; then
  fail "client-only install told the user to start both units" "$WORKDIR/sudo-client.txt"
fi
grep -F -q "cotfea-service enable --now client" "$WORKDIR/sudo-client.txt" || fail "client install missing its own enable command" "$WORKDIR/sudo-client.txt"
if grep -E -q 'enable --now server|cotfea-service status server' "$WORKDIR/sudo-client.txt"; then
  fail "client-only install told the user to operate the server" "$WORKDIR/sudo-client.txt"
fi
grep -F -q "cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/dpkg-sudo-client.log" || fail "client deb not passed to dpkg" "$WORKDIR/sudo-client.txt"
if grep -F -q "cotfea-server_" "$WORKDIR/dpkg-sudo-client.log"; then
  fail "client-only dpkg was given the server package" "$WORKDIR/sudo-client.txt"
fi
if [ -s "$WORKDIR/systemctl-sudo-client.log" ]; then
  fail "client-only install invoked systemctl" "$WORKDIR/sudo-client.txt"
fi
if [ -s "$WORKDIR/apt-sudo-client.log" ]; then
  fail "successful client dpkg still called apt-get" "$WORKDIR/sudo-client.txt"
fi

if grep -F -q "no published GitHub Release" "$live_log"; then
  printf 'ok live API has no release\n'
elif grep -F -q "rate limit" "$live_log"; then
  printf 'ok live API rate limited\n'
elif grep -F -q "verified " "$live_log" && grep -F -q "root is required" "$live_log"; then
  printf 'ok live API has a release and stopped before install\n'
else
  fail "live API result was not a clear no-release, rate-limit, or verified-then-root failure" "$live_log"
fi

printf 'all install.sh checks passed\n'
