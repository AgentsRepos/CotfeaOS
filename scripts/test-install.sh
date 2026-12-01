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
    printf '%s\n' "Package: $2" "Depends: nodejs (>= 18)"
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
      browser_download_url: scheme + "://example.invalid/" + name,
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
  mkdir -p "$root/usr/lib/cotfea-server" "$root/usr/bin" "$root/etc/cotfea" \
    "$root/lib/systemd/system" "$root/var/lib/cotfea"
  printf 'server\n' > "$root/usr/lib/cotfea-server/server.mjs"
  printf '#!/bin/sh\n' > "$root/usr/bin/cotfea-service"
  chmod 755 "$root/usr/bin/cotfea-service"
  printf '{}\n' > "$root/etc/cotfea/config.json"
  printf '[Service]\n' > "$root/lib/systemd/system/cotfea-server.service"
  tar -czf "$dest" -C "$root" --owner=0 --group=0 .
  rm -rf "$root"
}

make_client_tar() {
  dest=$1
  root=$(mktemp -d)
  mkdir -p "$root/usr/lib/cotfea-client" "$root/usr/share/cotfea-client" \
    "$root/lib/systemd/system"
  printf 'serve\n' > "$root/usr/lib/cotfea-client/serve.mjs"
  printf '<html></html>\n' > "$root/usr/share/cotfea-client/index.html"
  printf '[Service]\n' > "$root/lib/systemd/system/cotfea-client.service"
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

grep -q -- '--owner=0' "$ROOT/scripts/build.mjs" || fail "build.mjs must store tarball owner 0"
grep -q -- '--group=0' "$ROOT/scripts/build.mjs" || fail "build.mjs must store tarball group 0"
printf 'ok tarball owner flags\n'

help_log=$WORKDIR/help.txt
expect_ok "help" "$help_log" /bin/sh "$INSTALL" --help
grep -F -q -- '--local' "$help_log" || fail "help missing --local" "$help_log"
grep -F -q -- 'SHA256SUMS' "$help_log" || fail "help missing SHA256SUMS" "$help_log"
grep -F -q -- 'not enabled' "$help_log" || fail "help missing systemd note" "$help_log"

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
expect_fail "node missing" "Node.js >= 18 is not installed" "$WORKDIR/nonode.txt" \
  env PATH="$stub:/usr/bin:/bin" DPKG_LOG="$WORKDIR/dpkg-nonode.log" HOST_ARCH="$HOST" \
  /bin/sh "$INSTALL" --local "$good" --arch "$HOST"
if grep -F -q -- '-i ' "$WORKDIR/dpkg-nonode.log"; then
  fail "missing node invoked dpkg -i" "$WORKDIR/nonode.txt"
fi

nodebin=$WORKDIR/nodebin
mkdir -p "$nodebin"
write_fake_node "$nodebin/node" 12 v12.22.9
ln -s "$stub/dpkg" "$nodebin/dpkg"
: > "$WORKDIR/dpkg-oldnode.log"
expect_fail "node too old" "older than 18" "$WORKDIR/oldnode.txt" \
  env PATH="$nodebin:/usr/bin:/bin" DPKG_LOG="$WORKDIR/dpkg-oldnode.log" HOST_ARCH="$HOST" \
  /bin/sh "$INSTALL" --local "$good" --arch "$HOST"
grep -F -q "12.22.9" "$WORKDIR/oldnode.txt" || fail "old node message missing Ubuntu hint" "$WORKDIR/oldnode.txt"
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
chmod 755 "$sysbin/systemctl" "$sysbin/apt-get"
: > "$WORKDIR/dpkg-sudo.log"
: > "$WORKDIR/systemctl-sudo.log"
: > "$WORKDIR/apt-sudo.log"
expect_ok "stub dpkg install does not start systemd" "$WORKDIR/sudo.txt" \
  sudo -n env PATH="$sysbin:$ORIG_PATH" \
    DPKG_LOG="$WORKDIR/dpkg-sudo.log" \
    SYSTEMCTL_LOG="$WORKDIR/systemctl-sudo.log" \
    APT_LOG="$WORKDIR/apt-sudo.log" \
    HOST_ARCH="$HOST" \
    /bin/sh "$INSTALL" --local "$good" --arch "$HOST"
grep -F -q "installed both packages with dpkg" "$WORKDIR/sudo.txt" || fail "dpkg success text missing" "$WORKDIR/sudo.txt"
grep -F -q "does not enable or start" "$WORKDIR/sudo.txt" || fail "sudo install missing stopped-units note" "$WORKDIR/sudo.txt"
grep -F -q -- "-i " "$WORKDIR/dpkg-sudo.log" || fail "dpkg -i was not invoked" "$WORKDIR/sudo.txt"
grep -F -q "cotfea-server_0.2.0_${HOST}.deb" "$WORKDIR/dpkg-sudo.log" || fail "server deb not passed to dpkg" "$WORKDIR/sudo.txt"
grep -F -q "cotfea-client_0.2.0_${HOST}.deb" "$WORKDIR/dpkg-sudo.log" || fail "client deb not passed to dpkg" "$WORKDIR/sudo.txt"
if [ -s "$WORKDIR/systemctl-sudo.log" ]; then
  fail "install invoked systemctl" "$WORKDIR/sudo.txt"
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
