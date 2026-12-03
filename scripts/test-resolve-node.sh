#!/bin/sh
# Node lookup for the user who starts a systemd --user service.
# Installation does not call this. Fake node binaries stand in for nvm/fnm/mise/PATH.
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
unset NVM_DIR FNM_DIR VOLTA_HOME ASDF_DIR NODENV_ROOT N_PREFIX COTFEA_NODE \
  MISE_DATA_DIR MISE_INSTALLS_DIR XDG_DATA_HOME || true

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

# nvm's selected default still beats a newer mise install.
write_node "$home/.nvm/versions/node/v20.11.0/bin/node" 20.11.0
mkdir -p "$home/.nvm/alias"
printf 'v20.11.0\n' > "$home/.nvm/alias/default"
mise_node=$home/.local/share/mise/installs/node
write_node "$mise_node/26.13.1/bin/node" 26.13.1
ln -s 26.13.1 "$mise_node/latest"
picked=$(cotfea_resolve_node) || fail "nvm default was hidden by mise"
[ "$picked" = "$home/.nvm/versions/node/v20.11.0/bin/node" ] || fail "expected nvm over mise, got $picked"
printf 'ok nvm default beats mise\n'
rm -rf "$home/.nvm"

# mise latest is a real binary, including when PATH is empty of node
# (systemd --user). The shim is ignored: it would need mise on PATH.
PATH="/usr/bin:/bin"
write_node "$home/.local/share/mise/shims/node" 30.0.0
picked=$(cotfea_resolve_node) || fail "mise latest was not found with a clean PATH"
[ "$picked" = "$mise_node/latest/bin/node" ] || fail "expected mise latest on clean PATH, got $picked"
printf 'ok mise latest resolves with a clean PATH\n'

# A system node on PATH must not hide that install.
write_node "$workdir/sys/node" 18.20.4
PATH="$workdir/sys:/usr/bin:/bin"
picked=$(cotfea_resolve_node) || fail "mise latest was not found beside a PATH node"
[ "$picked" = "$mise_node/latest/bin/node" ] || fail "expected mise latest over PATH, got $picked"
printf 'ok mise latest beats a system PATH node\n'

# A usable latest alias wins over a higher concrete version.
rm -rf "$mise_node"
write_node "$mise_node/20.11.0/bin/node" 20.11.0
write_node "$mise_node/26.13.1/bin/node" 26.13.1
ln -s 20.11.0 "$mise_node/latest"
PATH="/usr/bin:/bin"
picked=$(cotfea_resolve_node) || fail "mise latest alias was not used"
[ "$picked" = "$mise_node/latest/bin/node" ] || fail "expected mise latest alias, got $picked"
printf 'ok mise latest alias beats a newer install\n'

# No latest link: newest install that is still >= 18.
rm -rf "$mise_node"
write_node "$mise_node/16.20.2/bin/node" 16.20.2
write_node "$mise_node/18.20.8/bin/node" 18.20.8
write_node "$mise_node/22.14.0/bin/node" 22.14.0
write_node "$mise_node/20.17.0/bin/node" 20.17.0
picked=$(cotfea_resolve_node) || fail "newest mise install was not found"
[ "$picked" = "$mise_node/22.14.0/bin/node" ] || fail "expected newest mise >= 18, got $picked"
printf 'ok mise picks the newest install >= 18\n'

# latest below 18 falls through to that newer install.
ln -s 16.20.2 "$mise_node/latest"
picked=$(cotfea_resolve_node) || fail "old mise latest did not fall through"
[ "$picked" = "$mise_node/22.14.0/bin/node" ] || fail "expected fallthrough past mise latest, got $picked"
printf 'ok old mise latest falls through\n'

# MISE_DATA_DIR wins over XDG_DATA_HOME and the default data dir.
rm -rf "$home/.local/share/mise"
write_node "$home/.local/share/mise/installs/node/20.11.0/bin/node" 20.11.0
ln -s 20.11.0 "$home/.local/share/mise/installs/node/latest"
xdg=$workdir/xdg
write_node "$xdg/mise/installs/node/18.20.8/bin/node" 18.20.8
ln -s 18.20.8 "$xdg/mise/installs/node/latest"
data=$workdir/mise-data
write_node "$data/installs/node/26.13.1/bin/node" 26.13.1
ln -s 26.13.1 "$data/installs/node/latest"
export XDG_DATA_HOME="$xdg"
export MISE_DATA_DIR="$data"
picked=$(cotfea_resolve_node) || fail "MISE_DATA_DIR was not used"
[ "$picked" = "$data/installs/node/latest/bin/node" ] || fail "expected MISE_DATA_DIR, got $picked"
printf 'ok MISE_DATA_DIR overrides XDG and ~/.local/share/mise\n'
unset MISE_DATA_DIR

# XDG_DATA_HOME/mise when MISE_DATA_DIR is unset.
picked=$(cotfea_resolve_node) || fail "XDG_DATA_HOME mise was not found"
[ "$picked" = "$xdg/mise/installs/node/latest/bin/node" ] || fail "expected XDG mise, got $picked"
printf 'ok XDG_DATA_HOME/mise\n'

# XDG_DATA_HOME with no mise directory falls back to the default.
XDG_DATA_HOME=$workdir/xdg-empty
mkdir -p "$XDG_DATA_HOME"
picked=$(cotfea_resolve_node) || fail "default mise was hidden by an empty XDG_DATA_HOME"
[ "$picked" = "$home/.local/share/mise/installs/node/latest/bin/node" ] || fail "expected default mise, got $picked"
printf 'ok empty XDG_DATA_HOME falls back to ~/.local/share/mise\n'
unset XDG_DATA_HOME

# MISE_INSTALLS_DIR is the installs root, not a shim directory.
installs=$workdir/mise-installs
write_node "$installs/node/22.21.0/bin/node" 22.21.0
ln -s 22.21.0 "$installs/node/latest"
export MISE_INSTALLS_DIR="$installs"
picked=$(cotfea_resolve_node) || fail "MISE_INSTALLS_DIR was not used"
[ "$picked" = "$installs/node/latest/bin/node" ] || fail "expected MISE_INSTALLS_DIR, got $picked"
printf 'ok MISE_INSTALLS_DIR\n'
unset MISE_INSTALLS_DIR

# COTFEA_NODE still wins, and an unusable value does not fall back to mise.
write_node "$workdir/explicit/node" 22.14.0
COTFEA_NODE=$workdir/explicit/node
picked=$(cotfea_resolve_node) || fail "COTFEA_NODE lost to mise"
[ "$picked" = "$COTFEA_NODE" ] || fail "expected COTFEA_NODE over mise, got $picked"
printf 'ok COTFEA_NODE beats mise\n'
COTFEA_NODE=$workdir/missing/node
if cotfea_resolve_node >/dev/null 2>"$workdir/err"; then
  fail "bad COTFEA_NODE fell back to mise"
fi
grep -q 'COTFEA_NODE' "$workdir/err" || fail "bad COTFEA_NODE over mise had no error"
unset COTFEA_NODE
printf 'ok bad COTFEA_NODE does not fall back to mise\n'

rm -rf "$home/.local/share/mise" "$data" "$xdg" "$installs"
unset MISE_DATA_DIR MISE_INSTALLS_DIR XDG_DATA_HOME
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

# update compares one package with install.sh --print-latest. Stubs stand in
# for dpkg-query, sudo, and the installer. PATH is only the stub dir plus
# /bin, so the real sudo and dpkg-query are not used.
installer=$workdir/install.sh
cat > "$installer" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$INSTALL_LOG"
if [ "$1" = "--print-latest" ]; then
  printf '%s\n' "${PUBLISHED_TAG:-v0.2.0}"
  exit 0
fi
exit "${INSTALL_RC:-0}"
EOF
chmod 755 "$installer"
cat > "$idbin/dpkg-query" <<'EOF'
#!/bin/sh
pkg=
for arg in "$@"; do
  pkg=$arg
done
case "$pkg" in
  cotfea-server) ver=${SERVER_VER:-} ;;
  cotfea-client) ver=${CLIENT_VER:-} ;;
  *) ver= ;;
esac
if [ -z "$ver" ] || [ "$ver" = missing ]; then
  echo "no packages found matching $pkg" >&2
  exit 1
fi
printf 'install ok installed %s\n' "$ver"
EOF
chmod 755 "$idbin/dpkg-query"
cat > "$idbin/sudo" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SUDO_LOG"
if [ "${SUDO_RC:-0}" != 0 ]; then
  exit "$SUDO_RC"
fi
if [ "$1" = "--" ]; then
  shift
fi
"$@"
EOF
chmod 755 "$idbin/sudo"
cleanbin=$workdir/cleanbin
mkdir -p "$cleanbin"
ln -s /bin/sh "$cleanbin/sh"
ln -s "$(command -v cat)" "$cleanbin/cat"
cat > "$idbin/id" <<'EOF'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' 1000
  exit 0
fi
exit 1
EOF

reset_update_logs() {
  : > "$workdir/sudo.log"
  : > "$workdir/install.log"
  : > "$workdir/systemctl.log"
}

run_update() {
  env PATH="$idbin:$cleanbin" HOME="$home" \
    SUDO_LOG="$workdir/sudo.log" \
    INSTALL_LOG="$workdir/install.log" \
    SYSTEMCTL_LOG="$workdir/systemctl.log" \
    SERVER_VER="${SERVER_VER:-}" \
    CLIENT_VER="${CLIENT_VER:-}" \
    PUBLISHED_TAG="${PUBLISHED_TAG:-v0.2.0}" \
    SUDO_RC="${SUDO_RC:-0}" \
    COTFEA_INSTALL_SH="$installer" \
    "$helper" update "$@"
}

SERVER_VER=0.2.0
CLIENT_VER=0.1.0
PUBLISHED_TAG=v0.2.0
SUDO_RC=0
reset_update_logs
run_update server >"$workdir/update-same.txt"
grep -F -q 'already at the latest published release' "$workdir/update-same.txt" || fail "same version did not say so" "$workdir/update-same.txt"
grep -F -qx -- '--print-latest' "$workdir/install.log" || fail "same version did not ask for the tag" "$workdir/update-same.txt"
if grep -F -q -- '--online' "$workdir/install.log"; then
  fail "same version reinstalled" "$workdir/update-same.txt"
fi
if [ -s "$workdir/sudo.log" ] || [ -s "$workdir/systemctl.log" ]; then
  fail "same version called sudo or systemctl" "$workdir/update-same.txt"
fi
printf 'ok update server already latest does not reinstall\n'

SERVER_VER=0.3.0
PUBLISHED_TAG=v0.2.0
reset_update_logs
run_update server >"$workdir/update-newer.txt"
grep -F -q 'not downgrading' "$workdir/update-newer.txt" || fail "newer install did not refuse downgrade" "$workdir/update-newer.txt"
if grep -F -q -- '--online' "$workdir/install.log"; then
  fail "newer install was downgraded" "$workdir/update-newer.txt"
fi
if [ -s "$workdir/sudo.log" ] || [ -s "$workdir/systemctl.log" ]; then
  fail "downgrade refusal called sudo or systemctl" "$workdir/update-newer.txt"
fi
printf 'ok update does not downgrade\n'

SERVER_VER=0.2.0-1
PUBLISHED_TAG=v0.2.0
reset_update_logs
run_update server >"$workdir/update-rev.txt"
grep -F -q 'not downgrading' "$workdir/update-rev.txt" || fail "debian revision was treated as older" "$workdir/update-rev.txt"
printf 'ok packaging revision newer than the tag is not downgraded\n'

SERVER_VER=0.9.0
CLIENT_VER=0.10.0
PUBLISHED_TAG=v0.10.0
reset_update_logs
run_update server >"$workdir/update-old.txt"
grep -F -q 'password prompt is expected' "$workdir/update-old.txt" || fail "upgrade did not warn about sudo" "$workdir/update-old.txt"
grep -F -q 'not enable' "$workdir/update-old.txt" || fail "upgrade did not say it skips enable" "$workdir/update-old.txt"
grep -F -q -- '--online server' "$workdir/install.log" || fail "upgrade did not install only server" "$workdir/update-old.txt"
if grep -F -q -- 'client' "$workdir/install.log"; then
  fail "update server also named client" "$workdir/update-old.txt"
fi
grep -F -q -- "-- sh $installer --online server" "$workdir/sudo.log" || fail "upgrade did not sudo install.sh" "$workdir/update-old.txt"
grep -F -qx -- '--user daemon-reload' "$workdir/systemctl.log" || fail "upgrade did not daemon-reload" "$workdir/update-old.txt"
grep -F -qx -- '--user restart cotfea-server.service' "$workdir/systemctl.log" || fail "upgrade did not restart only the server" "$workdir/update-old.txt"
if grep -F -q -- 'cotfea-client' "$workdir/systemctl.log"; then
  fail "update server restarted the client" "$workdir/update-old.txt"
fi
if grep -F -q -- 'enable' "$workdir/systemctl.log"; then
  fail "update enabled a unit" "$workdir/update-old.txt"
fi
printf 'ok update server installs an older package and restarts only that service\n'

reset_update_logs
run_update client >"$workdir/update-client-same.txt"
grep -F -q 'already at the latest published release' "$workdir/update-client-same.txt" || fail "client version was ignored" "$workdir/update-client-same.txt"
if grep -F -q -- '--online' "$workdir/install.log"; then
  fail "update client reinstalled a current client" "$workdir/update-client-same.txt"
fi
printf 'ok update client compares cotfea-client, not cotfea-server\n'

SERVER_VER=missing
PUBLISHED_TAG=v0.2.0
reset_update_logs
run_update server >"$workdir/update-missing.txt"
grep -F -q 'is not installed' "$workdir/update-missing.txt" || fail "missing package was not installed" "$workdir/update-missing.txt"
grep -F -q -- '--online server' "$workdir/install.log" || fail "missing package did not install server" "$workdir/update-missing.txt"
printf 'ok update installs a package that is not installed\n'

SERVER_VER=0.1.0
PUBLISHED_TAG=v0.2.0
rm -f "$idbin/sudo"
reset_update_logs
set +e
run_update server >"$workdir/update-nosudo.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "missing sudo exited $rc" "$workdir/update-nosudo.txt"
grep -F -q 'sudo is required' "$workdir/update-nosudo.txt" || fail "missing sudo had no error" "$workdir/update-nosudo.txt"
grep -F -q 'home directory was not created' "$workdir/update-nosudo.txt" || fail "missing sudo did not refuse a home install" "$workdir/update-nosudo.txt"
if grep -F -q -- '--online' "$workdir/install.log"; then
  fail "missing sudo still installed" "$workdir/update-nosudo.txt"
fi
if [ -s "$workdir/systemctl.log" ]; then
  fail "missing sudo called systemctl" "$workdir/update-nosudo.txt"
fi
printf 'ok update stops when sudo is missing\n'

cat > "$idbin/sudo" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SUDO_LOG"
if [ "${SUDO_RC:-0}" != 0 ]; then
  exit "$SUDO_RC"
fi
if [ "$1" = "--" ]; then
  shift
fi
"$@"
EOF
chmod 755 "$idbin/sudo"
SUDO_RC=1
reset_update_logs
set +e
run_update server >"$workdir/update-sudofail.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "failed sudo exited $rc" "$workdir/update-sudofail.txt"
grep -F -q 'sudo install.sh --online server failed' "$workdir/update-sudofail.txt" || fail "failed sudo had no error" "$workdir/update-sudofail.txt"
grep -F -q 'home-directory install was not used' "$workdir/update-sudofail.txt" || fail "failed sudo fell back toward a home install" "$workdir/update-sudofail.txt"
if [ -s "$workdir/systemctl.log" ]; then
  fail "failed sudo called systemctl" "$workdir/update-sudofail.txt"
fi
printf 'ok update stops when sudo fails\n'
SUDO_RC=0

rm -f "$idbin/dpkg-query"
reset_update_logs
set +e
run_update server >"$workdir/update-noquery.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "missing dpkg-query exited $rc" "$workdir/update-noquery.txt"
grep -F -q 'dpkg-query is unavailable' "$workdir/update-noquery.txt" || fail "missing dpkg-query had no error" "$workdir/update-noquery.txt"
if grep -F -q -- '--online' "$workdir/install.log"; then
  fail "missing dpkg-query still installed" "$workdir/update-noquery.txt"
fi
printf 'ok update does not guess without dpkg-query\n'
cat > "$idbin/dpkg-query" <<'EOF'
#!/bin/sh
pkg=
for arg in "$@"; do
  pkg=$arg
done
case "$pkg" in
  cotfea-server) ver=${SERVER_VER:-} ;;
  cotfea-client) ver=${CLIENT_VER:-} ;;
  *) ver= ;;
esac
if [ -z "$ver" ] || [ "$ver" = missing ]; then
  echo "no packages found matching $pkg" >&2
  exit 1
fi
printf 'install ok installed %s\n' "$ver"
EOF
chmod 755 "$idbin/dpkg-query"

SERVER_VER=not-a-version
reset_update_logs
set +e
run_update server >"$workdir/update-badver.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "unreadable version exited $rc" "$workdir/update-badver.txt"
grep -F -q 'cannot compare' "$workdir/update-badver.txt" || fail "unreadable version had no error" "$workdir/update-badver.txt"
if grep -F -q -- '--online' "$workdir/install.log"; then
  fail "unreadable version still installed" "$workdir/update-badver.txt"
fi
printf 'ok update does not guess an unreadable version\n'

set +e
run_update >"$workdir/update-noname.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "update without a service name exited $rc" "$workdir/update-noname.txt"
grep -F -q 'exactly one service name' "$workdir/update-noname.txt" || fail "missing update name was unclear" "$workdir/update-noname.txt"
printf 'ok update requires a service name\n'

set +e
run_update server client >"$workdir/update-both.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "update of two services exited $rc" "$workdir/update-both.txt"
grep -F -q 'one service only' "$workdir/update-both.txt" || fail "two-service update was unclear" "$workdir/update-both.txt"
printf 'ok update cannot operate on both services\n'

cat > "$idbin/id" <<'EOF'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' 0
  exit 0
fi
exit 1
EOF
SERVER_VER=0.9.0
PUBLISHED_TAG=v0.10.0
reset_update_logs
set +e
run_update server >"$workdir/update-root.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "root update exited $rc" "$workdir/update-root.txt"
grep -F -q 'this shell is root' "$workdir/update-root.txt" || fail "root update did not explain itself" "$workdir/update-root.txt"
grep -F -q 'cotfea-service restart server' "$workdir/update-root.txt" || fail "root update did not name the restart" "$workdir/update-root.txt"
grep -F -q -- '--online server' "$workdir/install.log" || fail "root update did not install" "$workdir/update-root.txt"
if [ -s "$workdir/sudo.log" ]; then
  fail "root update called sudo" "$workdir/update-root.txt"
fi
if [ -s "$workdir/systemctl.log" ]; then
  fail "root update called systemctl --user" "$workdir/update-root.txt"
fi
printf 'ok root update installs and does not call systemctl --user\n'

reset_update_logs
set +e
env PATH="$idbin:/bin" HOME="$home" SYSTEMCTL_LOG="$workdir/systemctl.log" \
  "$helper" update >"$workdir/update-root-name.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ] || fail "root update without a name exited $rc" "$workdir/update-root-name.txt"
if [ -s "$workdir/systemctl.log" ]; then
  fail "root update without a name called systemctl" "$workdir/update-root-name.txt"
fi
printf 'ok root update without a service name is refused\n'

: > "$workdir/systemctl.log"
set +e
env PATH="$idbin:/bin" HOME="$home" SYSTEMCTL_LOG="$workdir/systemctl.log" \
  "$helper" start server >"$workdir/root-start-again.txt" 2>&1
rc=$?
set -e
[ "$rc" -eq 78 ] || fail "root start after update support exited $rc"
if [ -s "$workdir/systemctl.log" ]; then
  fail "root start called systemctl"
fi
printf 'ok root is still refused for start\n'

printf 'update checks passed\n'
