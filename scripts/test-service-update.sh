#!/bin/sh
# Hermetic checks for cotfea-service update with an optional GitHub proxy.
# Fake curl/sudo/dpkg/systemctl keep the run offline and never touch /usr.
set -eu

if [ "$(id -u)" -eq 0 ]; then
  echo "run scripts/test-service-update.sh as a normal user" >&2
  exit 1
fi

ROOT=$(unset CDPATH; cd -- "$(dirname "$0")/.." && pwd)
SERVICE=$ROOT/packaging/cotfea-service.sh
ORIG_PATH=$PATH
WORKDIR=$(mktemp -d)
trap 'if [ -n "${KEEP_TEST_DIR:-}" ]; then printf "test dir: %s\n" "$WORKDIR"; else rm -rf "$WORKDIR"; fi' EXIT INT TERM

fail() {
  printf 'FAIL %s\n' "$1" >&2
  if [ -n "${2:-}" ] && [ -f "$2" ]; then
    printf '%s\n' '--- output ---' >&2
    cat "$2" >&2
  fi
  exit 1
}

contains() {
  file=$1
  needle=$2
  desc=$3
  grep -F -q -- "$needle" "$file" || fail "$desc" "$file"
}

refuses() {
  file=$1
  needle=$2
  desc=$3
  if grep -F -q -- "$needle" "$file"; then
    fail "$desc" "$file"
  fi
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
  *raw.githubusercontent.com*)
    cp "$FAKE_INSTALLER" "$dest"
    exit 0
    ;;
esac
printf 'unexpected curl URL: %s\n' "$url" >> "$CURL_LOG"
exit 1
EOF
  chmod 755 "$dest"
}

write_stubs() {
  bin=$1
  mkdir -p "$bin"
  write_fake_curl "$bin/curl"

  cat > "$bin/sudo" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SUDO_LOG"
if [ "$1" = "--" ]; then
  shift
fi
exec "$@"
EOF

  cat > "$bin/dpkg-query" <<'EOF'
#!/bin/sh
printf '%s\n' 'install ok installed 0.0.1'
EOF

  cat > "$bin/systemctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
EOF

  chmod 755 "$bin/sudo" "$bin/dpkg-query" "$bin/systemctl"

  cat > "$WORKDIR/fake-install.sh" <<'EOF'
#!/bin/sh
# The real installer checks release SHA256SUMS; this stand-in records calls.
printf '%s\n' "$*" >> "$INSTALL_LOG"
for arg in "$@"; do
  if [ "$arg" = "--print-latest" ]; then
    printf '%s\n' 'v0.1.0'
    exit 0
  fi
done
exit 0
EOF
  chmod 755 "$WORKDIR/fake-install.sh"
}

reset_logs() {
  : > "$WORKDIR/curl.log"
  : > "$WORKDIR/sudo.log"
  : > "$WORKDIR/install.log"
  : > "$WORKDIR/systemctl.log"
}

env_with_stubs() {
  env -u COTFEA_INSTALL_SH \
    PATH="$STUB:$ORIG_PATH" HOME="$WORKDIR/home" \
    CURL_LOG="$WORKDIR/curl.log" SUDO_LOG="$WORKDIR/sudo.log" \
    INSTALL_LOG="$WORKDIR/install.log" SYSTEMCTL_LOG="$WORKDIR/systemctl.log" \
    FAKE_INSTALLER="$WORKDIR/fake-install.sh" \
    "$@"
}

# Usage: run_update LOG [ENV_PREFIX...]  (the service always updates server)
run_update() {
  log=$1
  shift
  reset_logs
  env_with_stubs "$@" /bin/sh "$SERVICE" update server >"$log" 2>&1
}

# Usage: run_update_with_args LOG [COTFEA-SERVICE-ARGS...]
# Sets run_rc so callers can also assert an expected failure.
run_update_with_args() {
  log=$1
  shift
  reset_logs
  set +e
  env_with_stubs env -u COTFEA_GITHUB_PROXY \
    /bin/sh "$SERVICE" update server "$@" >"$log" 2>&1
  run_rc=$?
  set -e
}

sh -n "$SERVICE"
dash -n "$SERVICE"
bash -n "$SERVICE"
printf 'ok cotfea-service syntax\n'

mkdir -p "$WORKDIR/home"
STUB=$WORKDIR/stub
write_stubs "$STUB"

no_proxy_log=$WORKDIR/no-proxy.txt
run_update "$no_proxy_log" env
contains "$WORKDIR/curl.log" 'https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh' 'installer URL without proxy'
refuses "$WORKDIR/curl.log" 'proxy.example' 'no-proxy run used a proxy'
refuses "$WORKDIR/install.log" '--github-prefix' 'no-proxy run passed --github-prefix'
contains "$WORKDIR/sudo.log" '--online server' 'sudo install without proxy'
contains "$WORKDIR/install.log" '--print-latest' 'print-latest was called'
contains "$WORKDIR/systemctl.log" 'restart cotfea-server.service' 'only the server unit was restarted'
refuses "$WORKDIR/systemctl.log" 'cotfea-client.service' 'client unit was restarted'
printf 'ok update keeps URLs unchanged without a proxy\n'

cli_log=$WORKDIR/cli-proxy.txt
run_update_with_args "$cli_log" --github-prefix https://proxy.example
[ "$run_rc" -eq 0 ] || fail "proxied update exited $run_rc" "$cli_log"
contains "$WORKDIR/curl.log" 'https://proxy.example/raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh' 'installer URL through proxy'
refuses "$WORKDIR/curl.log" 'https://https://' 'installer URL doubled https://'
contains "$WORKDIR/install.log" '--print-latest --github-prefix proxy.example' 'print-latest received the proxy'
contains "$WORKDIR/sudo.log" '--online --github-prefix proxy.example server' 'sudo install received the proxy'
contains "$WORKDIR/systemctl.log" 'restart cotfea-server.service' 'server restarted after proxied update'
printf 'ok update forwards --github-prefix through sudo to install.sh\n'

equals_log=$WORKDIR/equals-proxy.txt
run_update_with_args "$equals_log" --github-prefix=https://proxy.example
[ "$run_rc" -eq 0 ] || fail "equals-form proxied update exited $run_rc" "$equals_log"
contains "$WORKDIR/install.log" '--print-latest --github-prefix proxy.example' 'equals form reached print-latest'
contains "$WORKDIR/sudo.log" '--online --github-prefix proxy.example server' 'equals form reached sudo install'
printf 'ok update forwards --github-prefix= through sudo to install.sh\n'

env_log=$WORKDIR/env-proxy.txt
run_update "$env_log" env COTFEA_GITHUB_PROXY=proxy.example
contains "$WORKDIR/curl.log" 'https://proxy.example/raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh' 'env installer URL through proxy'
contains "$WORKDIR/install.log" '--print-latest --github-prefix proxy.example' 'env prefix reached print-latest'
contains "$WORKDIR/sudo.log" '--online --github-prefix proxy.example server' 'env prefix reached sudo install'
printf 'ok COTFEA_GITHUB_PROXY is forwarded as a CLI argument\n'

bad_log=$WORKDIR/bad-proxy.txt
run_update_with_args "$bad_log" --github-prefix http://proxy.example
[ "$run_rc" -ne 0 ] || fail 'http proxy was accepted' "$bad_log"
if [ ! -s "$bad_log" ]; then
  fail 'http proxy run produced no output'
fi
contains "$bad_log" 'must be HTTPS' 'http proxy rejection message'
printf 'ok invalid update proxy prefixes are refused\n'

printf 'all cotfea-service update checks passed\n'
