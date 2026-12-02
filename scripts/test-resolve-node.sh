#!/bin/sh
# Node lookup for the user who starts a systemd --user service.
# Installation does not call this. Fake node binaries stand in for nvm/fnm/PATH.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
RESOLVER=$ROOT/packaging/resolve-node.sh
fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

workdir=$(mktemp -d)
trap 'PATH=/usr/bin:/bin; rm -rf "$workdir"' EXIT
ORIG_PATH=$PATH

write_node() {
  dest=$1
  ver=$2
  mkdir -p "$(dirname "$dest")"
  cat > "$dest" <<EOF
#!/bin/sh
case "\$1" in
  -p)
    case "\$2" in
      'process.versions.node.split(".")[0]') printf '%s\n' '${ver%%.*}' ;;
      process.versions.node) printf '%s\n' '$ver' ;;
      *) printf 'unexpected -p %s\n' "\$2" >&2; exit 1 ;;
    esac
    ;;
  -v) printf 'v%s\n' '$ver' ;;
  *) exit 1 ;;
esac
EOF
  chmod 755 "$dest"
}

# shellcheck disable=SC1090
. "$RESOLVER"

home=$workdir/home
mkdir -p "$home"
export HOME=$home
unset NVM_DIR FNM_DIR VOLTA_HOME ASDF_DIR NODENV_ROOT N_PREFIX COTFEA_NODE || true

# PATH node 12 must not win over an nvm default of 20.
write_node "$workdir/old/node" 12.22.9
write_node "$home/.nvm/versions/node/v20.11.0/bin/node" 20.11.0
mkdir -p "$home/.nvm/alias"
printf 'v20.11.0\n' > "$home/.nvm/alias/default"
PATH="$workdir/old:/usr/bin:/bin"
picked=$(cotfea_resolve_node) || fail "nvm default was not found"
[ "$picked" = "$home/.nvm/versions/node/v20.11.0/bin/node" ] || fail "expected nvm default, got $picked"
printf 'ok nvm default beats an old PATH node\n'

# An old nvm default falls through to a newer install.
printf 'v12.22.9\n' > "$home/.nvm/alias/default"
write_node "$home/.nvm/versions/node/v12.22.9/bin/node" 12.22.9
write_node "$home/.nvm/versions/node/v22.1.0/bin/node" 22.1.0
picked=$(cotfea_resolve_node) || fail "newer nvm install was not found"
[ "$picked" = "$home/.nvm/versions/node/v22.1.0/bin/node" ] || fail "expected newest nvm >= 18, got $picked"
printf 'ok old nvm default falls through to Node 22\n'

# fnm alias is used when nvm is absent.
rm -rf "$home/.nvm"
write_node "$home/.local/share/fnm/aliases/default/bin/node" 20.10.0
picked=$(cotfea_resolve_node) || fail "fnm default was not found"
[ "$picked" = "$home/.local/share/fnm/aliases/default/bin/node" ] || fail "expected fnm, got $picked"
printf 'ok fnm default\n'

# volta, then asdf, then PATH, then explicit COTFEA_NODE.
rm -rf "$home/.local"
write_node "$home/.volta/bin/node" 18.19.0
picked=$(cotfea_resolve_node) || fail "volta was not found"
[ "$picked" = "$home/.volta/bin/node" ] || fail "expected volta, got $picked"
printf 'ok volta\n'

rm -rf "$home/.volta"
write_node "$home/.asdf/shims/node" 20.0.0
picked=$(cotfea_resolve_node) || fail "asdf was not found"
[ "$picked" = "$home/.asdf/shims/node" ] || fail "expected asdf, got $picked"
printf 'ok asdf\n'

rm -rf "$home/.asdf"
write_node "$workdir/path/node" 18.20.0
PATH="$workdir/path:/usr/bin:/bin"
picked=$(cotfea_resolve_node) || fail "PATH node >= 18 was not found"
[ "$picked" = "$workdir/path/node" ] || fail "expected PATH node, got $picked"
printf 'ok PATH node >= 18\n'

write_node "$workdir/explicit/node" 22.14.0
COTFEA_NODE=$workdir/explicit/node
picked=$(cotfea_resolve_node) || fail "COTFEA_NODE was not used"
[ "$picked" = "$COTFEA_NODE" ] || fail "expected COTFEA_NODE, got $picked"
printf 'ok COTFEA_NODE\n'

COTFEA_NODE=$workdir/missing/node
if cotfea_resolve_node >/dev/null 2>"$workdir/err"; then
  fail "missing COTFEA_NODE should fail"
fi
grep -q 'COTFEA_NODE' "$workdir/err" || fail "missing COTFEA_NODE had no error"
printf 'ok bad COTFEA_NODE is refused\n'

unset COTFEA_NODE
PATH="$workdir/old:/usr/bin:/bin"
rm -rf "$home"
mkdir -p "$home"
if cotfea_resolve_node >/dev/null 2>"$workdir/err"; then
  fail "node 12 alone should fail"
fi
grep -q 'Node.js >= 18' "$workdir/err" || fail "missing node message was unclear"
printf 'ok nothing >= 18 is refused\n'

# One CLI, one service per command. Root is refused before systemctl.
helper=$ROOT/packaging/cotfea-service.sh
idbin=$workdir/idbin
mkdir -p "$idbin"
cat > "$idbin/id" <<'EOF'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' 0
  exit 0
fi
exit 1
EOF
chmod 755 "$idbin/id"
cat > "$idbin/systemctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
exit 0
EOF
chmod 755 "$idbin/systemctl"
: > "$workdir/systemctl.log"
set +e
env PATH="$idbin:$PATH" SYSTEMCTL_LOG="$workdir/systemctl.log" \
  "$helper" start server >"$workdir/root-start.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 78 ] || fail "root helper start exited $rc"
if [ -s "$workdir/systemctl.log" ]; then
  fail "root helper called systemctl"
fi
printf 'ok helper refuses root before systemctl\n'

cat > "$idbin/id" <<'EOF'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' 1000
  exit 0
fi
exit 1
EOF
: > "$workdir/systemctl.log"
set +e
env PATH="$idbin:/usr/bin:/bin" SYSTEMCTL_LOG="$workdir/systemctl.log" HOME="$home" \
  "$helper" start >"$workdir/missing.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "start without a service name exited $rc"
if [ -s "$workdir/systemctl.log" ]; then
  fail "start without a service name called systemctl"
fi
printf 'ok missing service name is refused\n'

: > "$workdir/systemctl.log"
set +e
env PATH="$idbin:/usr/bin:/bin" SYSTEMCTL_LOG="$workdir/systemctl.log" HOME="$home" \
  "$helper" start server client >"$workdir/both.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "start of two services exited $rc"
if [ -s "$workdir/systemctl.log" ]; then
  fail "start of two services called systemctl"
fi
printf 'ok one command cannot operate on both services\n'

: > "$workdir/systemctl.log"
env PATH="$idbin:/usr/bin:/bin" SYSTEMCTL_LOG="$workdir/systemctl.log" HOME="$home" \
  "$helper" start server
grep -F -qx -- '--user start cotfea-server.service' "$workdir/systemctl.log" || fail "start server did not use systemctl --user"
printf 'ok helper start server is systemctl --user\n'

: > "$workdir/systemctl.log"
env PATH="$idbin:/usr/bin:/bin" SYSTEMCTL_LOG="$workdir/systemctl.log" HOME="$home" \
  "$helper" enable --now client
grep -F -qx -- '--user enable --now cotfea-client.service' "$workdir/systemctl.log" || fail "enable --now client was wrong"
printf 'ok enable --now is one service\n'

: > "$workdir/systemctl.log"
env PATH="$idbin:/usr/bin:/bin" SYSTEMCTL_LOG="$workdir/systemctl.log" HOME="$home" \
  "$helper" daemon-reload
grep -F -qx -- '--user daemon-reload' "$workdir/systemctl.log" || fail "daemon-reload did not use systemctl --user"
printf 'ok helper daemon-reload is systemctl --user\n'

set +e
env PATH="$idbin:/usr/bin:/bin" SYSTEMCTL_LOG="$workdir/systemctl.log" HOME="$home" \
  "$helper" daemon-reload server >"$workdir/reload-name.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "daemon-reload with a service name exited $rc"
printf 'ok daemon-reload takes no service name\n'

# Drop the runner's XDG_* and systemd directory variables. Otherwise env
# honors those and the default ~/.config / ~/.local/state paths never appear.
out=$(env -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
  -u CONFIGURATION_DIRECTORY -u STATE_DIRECTORY \
  -u COTFEA_CONFIG -u COTFEA_DATA_DIR \
  PATH="$idbin:$workdir/path" HOME="$home" COTFEA_RESOLVE_NODE="$RESOLVER" \
  "$helper" env server)
printf '%s\n' "$out" | grep -q "export COTFEA_SYSTEMD='user'" || fail "env did not mark user systemd"
printf '%s\n' "$out" | grep -q "$home/.config/cotfea/config.json" || fail "env config path is not XDG"
printf '%s\n' "$out" | grep -q "$home/.local/state/cotfea" || fail "env data path is not XDG state"
printf '%s\n' "$out" | grep -q "$workdir/path/node" || fail "env did not resolve PATH node"
printf 'ok helper env prints per-user paths and node\n'

cat > "$idbin/id" <<'EOF'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' 0
  exit 0
fi
exit 1
EOF
set +e
env PATH="$idbin:/usr/bin:/bin" HOME="$home" COTFEA_RESOLVE_NODE="$RESOLVER" \
  "$helper" run client >"$workdir/client-root.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 78 ] || fail "run client as root exited $rc"
printf 'ok run client refuses root\n'

printf 'resolve-node checks passed\n'
