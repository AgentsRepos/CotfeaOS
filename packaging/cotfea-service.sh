#!/bin/sh
# cotfea-service -- one CLI for both CotfeaOS user services.
#
#   cotfea-service start server
#   cotfea-service stop client
#   cotfea-service restart server
#   cotfea-service status client
#   cotfea-service enable --now server
#   cotfea-service disable client
#   cotfea-service daemon-reload
#   cotfea-service env server
#   cotfea-service run server          (systemd ExecStart only)
#   cotfea-service update server
#   cotfea-service update client
#   cotfea-service update server --github-prefix gh-proxy.example
#
# Every start/stop/restart/status/enable/disable/run/env/update names exactly
# one of: server, client. Omitting the name is an error. Naming both is an
# error. daemon-reload reloads this user's systemd manager and takes no
# service name.
#
# start/stop/restart/status/enable/disable/run/env/daemon-reload always use
# systemctl --user and refuse root (exit 78). They do not use sudo and do
# not enable linger.
#
# update installs the latest published package for that one service by running
# install.sh from this repository's main branch. install.sh checks the
# release SHA256SUMS. Packages live under /usr; there is no home-directory
# install. A non-root update asks sudo to run install.sh and says that a
# password prompt is expected. If sudo is missing or fails, update stops.
# The same version is not reinstalled and is not restarted. A newer local
# package is not downgraded. After a newer package is installed, update
# daemon-reloads this user's manager and restarts only that service. It does
# not enable the unit and does not enable linger. If update itself is root,
# it runs install.sh directly and does not call systemctl --user.
#
# update accepts --github-prefix PREFIX or COTFEA_GITHUB_PROXY for the installer URL,
# the release API, and release assets. It passes the prefix as an explicit
# --github-prefix argument to install.sh, including through sudo.
set -e

SERVER_UNIT="cotfea-server.service"
CLIENT_UNIT="cotfea-client.service"
SERVER_ENTRY="/usr/lib/cotfea-server/server.mjs"
CLIENT_ENTRY="/usr/lib/cotfea-client/serve.mjs"
INSTALLER_URL="https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh"
install_tmp=
proxy_prefix=${COTFEA_GITHUB_PROXY:-}
proxy_given=0

usage() {
    cat >&2 <<'EOF'
Usage: cotfea-service <command> <server|client> [--now]
       cotfea-service daemon-reload
       cotfea-service update <server|client> [--github-prefix PREFIX]

One command operates on one service. It never starts, stops, restarts,
enables, disables, or updates both units together. Omitting the service
name is an error.

  start <server|client>           systemctl --user start
  stop <server|client>            systemctl --user stop
  restart <server|client>         systemctl --user restart
  status <server|client>          systemctl --user status
  enable <server|client> [--now]  systemctl --user enable [--now]
  disable <server|client> [--now] systemctl --user disable [--now]
  env <server|client>             print paths for that one service
  run <server|client>             foreground (systemd ExecStart only)
  daemon-reload                   systemctl --user daemon-reload
  update <server|client>          install the latest published package for
                                  that service, then reload and restart only
                                  that service. Does not enable.
  --github-prefix PREFIX  update only: read GitHub URLs as
                                  https://PREFIX/HOST/... (also read from
                                  COTFEA_GITHUB_PROXY). --github-prefix=PREFIX
                                  is also accepted. Passed to install.sh
                                  even when sudo clears the environment.

Do not prefix these commands with sudo. Root is refused for every command
except update. update asks sudo itself when it needs to write /usr.
This script does not run loginctl enable-linger.
一条命令只操作一个服务。省略服务名会报错，不会默认操作两个。
update server 只更新 cotfea-server，update client 只更新 cotfea-client。
EOF
    exit 2
}

normalize_proxy_prefix() {
    p=$1
    if [ -z "$p" ] && [ "$proxy_given" -eq 0 ]; then
        proxy_prefix=
        return 0
    fi
    case "$p" in
        https://*) p=${p#https://} ;;
        http://*)
            echo "cotfea-service: --github-prefix must be HTTPS; pass a host or an https:// prefix, not http://" >&2
            exit 2
            ;;
    esac
    while :; do
        case "$p" in
            */) p=${p%/} ;;
            *) break ;;
        esac
    done
    case "$p" in
        ''|*[!A-Za-z0-9._~:/+%=-]*)
            echo "cotfea-service: --github-prefix must be a host or path such as gh-proxy.example (got: ${1})" >&2
            exit 2
            ;;
    esac
    proxy_prefix=$p
}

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

refuse_root() {
    if [ "$(id -u)" -eq 0 ]; then
        echo "cotfea-service: refusing to run as root. Use systemctl --user as the normal user who should own the process and the terminal shell." >&2
        exit 78
    fi
}

require_systemctl() {
    if ! command -v systemctl >/dev/null 2>&1; then
        echo "cotfea-service: systemctl not found; '$1' requires systemd" >&2
        exit 1
    fi
}

require_home() {
    if [ -z "${HOME:-}" ]; then
        echo "cotfea-service: HOME is not set; cannot place per-user config and data" >&2
        exit 1
    fi
}

resolve_config_path() {
    if [ -n "${COTFEA_CONFIG:-}" ]; then
        printf '%s\n' "$COTFEA_CONFIG"
        return 0
    fi
    if [ -n "${CONFIGURATION_DIRECTORY:-}" ]; then
        first=${CONFIGURATION_DIRECTORY%%:*}
        printf '%s/config.json\n' "$first"
        return 0
    fi
    require_home
    if [ -n "${XDG_CONFIG_HOME:-}" ]; then
        printf '%s/cotfea/config.json\n' "$XDG_CONFIG_HOME"
    else
        printf '%s/.config/cotfea/config.json\n' "$HOME"
    fi
}

resolve_data_dir() {
    if [ -n "${COTFEA_DATA_DIR:-}" ]; then
        printf '%s\n' "$COTFEA_DATA_DIR"
        return 0
    fi
    if [ -n "${STATE_DIRECTORY:-}" ]; then
        first=${STATE_DIRECTORY%%:*}
        printf '%s\n' "$first"
        return 0
    fi
    require_home
    if [ -n "${XDG_STATE_HOME:-}" ]; then
        printf '%s/cotfea\n' "$XDG_STATE_HOME"
    else
        printf '%s/.local/state/cotfea\n' "$HOME"
    fi
}

script_dir() {
    self=$0
    if [ -L "$self" ]; then
        link=$(readlink "$self") || link=$self
        case "$link" in
            /*) self=$link ;;
            *) self="$(CDPATH= cd -- "$(dirname "$0")" && pwd)/$link" ;;
        esac
    fi
    CDPATH= cd -- "$(dirname "$self")" && pwd
}

load_resolver() {
    if [ -n "${COTFEA_RESOLVE_NODE:-}" ]; then
        # shellcheck disable=SC1090
        . "$COTFEA_RESOLVE_NODE"
        return 0
    fi
    dir=$(script_dir)
    if [ -f "$dir/resolve-node.sh" ]; then
        # shellcheck disable=SC1090
        . "$dir/resolve-node.sh"
        return 0
    fi
    if [ -f /usr/lib/cotfea-server/resolve-node.sh ]; then
        # shellcheck disable=SC1091
        . /usr/lib/cotfea-server/resolve-node.sh
        return 0
    fi
    if [ -f /usr/lib/cotfea-client/resolve-node.sh ]; then
        # shellcheck disable=SC1091
        . /usr/lib/cotfea-client/resolve-node.sh
        return 0
    fi
    echo "cotfea-service: missing resolve-node.sh" >&2
    exit 78
}

prepare_user_session() {
    if [ -z "${XDG_RUNTIME_DIR:-}" ]; then
        runtime="/run/user/$(id -u)"
        if [ -d "$runtime" ]; then
            XDG_RUNTIME_DIR=$runtime
            export XDG_RUNTIME_DIR
        fi
    fi
}

unit_for() {
    case "$1" in
        server) printf '%s\n' "$SERVER_UNIT" ;;
        client) printf '%s\n' "$CLIENT_UNIT" ;;
        *)
            echo "cotfea-service: service must be 'server' or 'client', not '${1:-}'." >&2
            echo "cotfea-service: one command never operates on both services." >&2
            usage
            ;;
    esac
}

# Read one service name. --now is allowed only when the second argument is "now".
# Sets UNIT and NOW. Rejects a second service name.
parse_service_args() {
    allow_now=$1
    shift
    UNIT=
    NOW=0
    for arg in "$@"; do
        case "$arg" in
            --now)
                if [ "$allow_now" -ne 1 ]; then
                    echo "cotfea-service: --now is only valid with enable or disable." >&2
                    usage
                fi
                if [ "$NOW" -eq 1 ]; then
                    echo "cotfea-service: --now was given twice." >&2
                    usage
                fi
                NOW=1
                ;;
            server|client)
                if [ -n "$UNIT" ]; then
                    echo "cotfea-service: one command operates on one service only." >&2
                    usage
                fi
                UNIT=$(unit_for "$arg")
                ;;
            *)
                echo "cotfea-service: unknown argument: $arg" >&2
                usage
                ;;
        esac
    done
    if [ -z "$UNIT" ]; then
        echo "cotfea-service: missing service name (server or client)." >&2
        usage
    fi
}

pkg_num() {
    n=$1
    while :; do
        case "$n" in
            0) break ;;
            0*) n=${n#0} ;;
            *) break ;;
        esac
    done
    [ -n "$n" ] || n=0
    printf '%s' "$n"
}

norm_ver() {
    v=$1
    while :; do
        case "$v" in
            [[:space:]]*) v=${v#?} ;;
            *[[:space:]]) v=${v%?} ;;
            *) break ;;
        esac
    done
    case "$v" in
        v*) v=${v#v} ;;
    esac
    case "$v" in
        [0-9]*:*) v=${v#*:} ;;
    esac
    printf '%s' "$v"
}

# stdout is newer, older, or same: how installed ($1) compares with published ($2).
# return 1 when either value is not a dotted numeric version, optionally
# with a numeric Debian revision.
pkg_relation() {
    a=$(norm_ver "$1")
    b=$(norm_ver "$2")
    [ -n "$a" ] && [ -n "$b" ] || return 1
    case "$a" in
        [0-9]*) ;;
        *) return 1 ;;
    esac
    case "$b" in
        [0-9]*) ;;
        *) return 1 ;;
    esac
    case "$a" in
        *-*) a_up=${a%%-*}; a_rev=${a#*-} ;;
        *) a_up=$a; a_rev= ;;
    esac
    case "$b" in
        *-*) b_up=${b%%-*}; b_rev=${b#*-} ;;
        *) b_up=$b; b_rev= ;;
    esac
    up=$(cmp_dot "$a_up" "$b_up") || return 1
    case "$up" in
        newer|older)
            printf '%s\n' "$up"
            return 0
            ;;
        same) ;;
        *) return 1 ;;
    esac
    if [ -z "$a_rev" ] && [ -z "$b_rev" ]; then
        printf 'same\n'
        return 0
    fi
    if [ -z "$a_rev" ]; then
        printf 'older\n'
        return 0
    fi
    if [ -z "$b_rev" ]; then
        printf 'newer\n'
        return 0
    fi
    case "$a_rev" in
        *[!0-9]*) return 1 ;;
    esac
    case "$b_rev" in
        *[!0-9]*) return 1 ;;
    esac
    a_rev=$(pkg_num "$a_rev")
    b_rev=$(pkg_num "$b_rev")
    if [ "$a_rev" -gt "$b_rev" ]; then
        printf 'newer\n'
    elif [ "$a_rev" -lt "$b_rev" ]; then
        printf 'older\n'
    else
        printf 'same\n'
    fi
}

cmp_dot() {
    x=$1
    y=$2
    while [ -n "$x" ] || [ -n "$y" ]; do
        case "$x" in
            *.*) xa=${x%%.*}; x=${x#*.} ;;
            *) xa=${x:-0}; x= ;;
        esac
        case "$y" in
            *.*) ya=${y%%.*}; y=${y#*.} ;;
            *) ya=${y:-0}; y= ;;
        esac
        case "$xa" in
            ''|*[!0-9]*) return 1 ;;
        esac
        case "$ya" in
            ''|*[!0-9]*) return 1 ;;
        esac
        xa=$(pkg_num "$xa")
        ya=$(pkg_num "$ya")
        if [ "$xa" -gt "$ya" ]; then
            printf 'newer\n'
            return 0
        fi
        if [ "$xa" -lt "$ya" ]; then
            printf 'older\n'
            return 0
        fi
    done
    printf 'same\n'
}

# stdout is the installed version. return 1 when the package is not installed.
# return 2 when dpkg-query itself is unavailable, so update does not guess.
installed_version() {
    pkg=$1
    command -v dpkg-query >/dev/null 2>&1 || return 2
    line=$(dpkg-query -W -f '${Status} ${Version}' "$pkg" 2>/dev/null) || return 1
    case "$line" in
        "install ok installed "*)
            printf '%s\n' "${line#install ok installed }"
            ;;
        *)
            return 1
            ;;
    esac
}

cleanup_installer() {
    if [ -n "${install_tmp:-}" ]; then
        rm -f "$install_tmp"
        install_tmp=
    fi
}

resolve_installer() {
    if [ -n "${COTFEA_INSTALL_SH:-}" ]; then
        case "$COTFEA_INSTALL_SH" in
            /*)
                if [ ! -f "$COTFEA_INSTALL_SH" ]; then
                    echo "cotfea-service: COTFEA_INSTALL_SH not found: $COTFEA_INSTALL_SH" >&2
                    exit 1
                fi
                installer_path=$COTFEA_INSTALL_SH
                return 0
                ;;
            *)
                echo "cotfea-service: COTFEA_INSTALL_SH must be an absolute path" >&2
                exit 2
                ;;
        esac
    fi
    dir=$(script_dir)
    if [ -f "$dir/install.sh" ]; then
        installer_path=$dir/install.sh
        return 0
    fi
    command -v curl >/dev/null 2>&1 || {
        echo "cotfea-service: install.sh is not next to cotfea-service, and curl is not available to fetch it." >&2
        exit 1
    }
    install_tmp=$(mktemp)
    trap cleanup_installer EXIT HUP INT TERM
    installer_url=$(proxied_url "$INSTALLER_URL")
    echo "cotfea-service: fetching install.sh from ${installer_url}." >&2
    echo "cotfea-service: package files are still checked with that release's SHA256SUMS." >&2
    curl -fsSL --proto '=https' --proto-redir '=https' -o "$install_tmp" "$installer_url" || {
        echo "cotfea-service: could not download install.sh" >&2
        exit 1
    }
    first=$(sed -n '1p' "$install_tmp" || true)
    case "$first" in
        "#!"*) ;;
        *)
            echo "cotfea-service: downloaded install.sh does not start with a shell shebang" >&2
            exit 1
            ;;
    esac
    if ! grep -q 'SHA256SUMS' "$install_tmp"; then
        echo "cotfea-service: downloaded install.sh does not verify SHA256SUMS" >&2
        exit 1
    fi
    installer_path=$install_tmp
}

run_installer() {
    selector=$1
    proxy_arg=
    if [ -n "$proxy_prefix" ]; then
        proxy_arg=" --github-prefix ${proxy_prefix}"
    fi
    printf '%s\n' "cotfea-service: updating the system install of cotfea-${selector} under /usr."
    printf '%s\n' "cotfea-service: install.sh --online${proxy_arg} ${selector} checks that release's SHA256SUMS and installs only that package."
    printf '%s\n' "cotfea-service: the unit is not enabled, and linger is not enabled."
    run_install() {
        if [ -n "$proxy_prefix" ]; then
            "$@" --online --github-prefix "$proxy_prefix" "$selector"
        else
            "$@" --online "$selector"
        fi
    }
    if [ "$(id -u)" -eq 0 ]; then
        run_install sh "$installer"
        return 0
    fi
    if ! command -v sudo >/dev/null 2>&1; then
        cat >&2 <<EOF
cotfea-service: sudo is required to update /usr and was not found.
cotfea-service: the install was not changed. A copy under the home directory was not created.
cotfea-service: re-run the installer as root: sh ${installer} --online${proxy_arg} ${selector}
EOF
        exit 1
    fi
    printf '%s\n' "cotfea-service: requesting sudo to run install.sh --online${proxy_arg} ${selector}. A password prompt is expected when this account has no cached sudo credential."
    if ! run_install sudo -- sh "$installer"; then
        cat >&2 <<EOF
cotfea-service: sudo install.sh --online${proxy_arg} ${selector} failed.
cotfea-service: the system install was not changed. A home-directory install was not used instead.
EOF
        exit 1
    fi
}

cmd_update() {
    if [ $# -eq 0 ]; then
        echo "cotfea-service: update needs exactly one service name (server or client)." >&2
        usage
    fi
    svc=
    while [ $# -gt 0 ]; do
        case "$1" in
            --github-prefix)
                [ $# -ge 2 ] || {
                    echo "cotfea-service: --github-prefix needs a prefix (host or https:// URL)." >&2
                    usage
                }
                proxy_prefix=$2
                proxy_given=1
                shift 2
                ;;
            --github-prefix=*)
                proxy_prefix=${1#--github-prefix=}
                proxy_given=1
                shift
                ;;
            server|client)
                if [ -n "$svc" ]; then
                    echo "cotfea-service: update operates on one service only." >&2
                    usage
                fi
                svc=$1
                shift
                ;;
            *)
                echo "cotfea-service: unknown argument: $1" >&2
                usage
                ;;
        esac
    done
    normalize_proxy_prefix "$proxy_prefix"
    case "$svc" in
        server) pkg=cotfea-server; unit=$SERVER_UNIT ;;
        client) pkg=cotfea-client; unit=$CLIENT_UNIT ;;
        *)
            echo "cotfea-service: update needs exactly one service name (server or client)." >&2
            usage
            ;;
    esac

    resolve_installer
    installer=$installer_path
    if [ -n "$proxy_prefix" ]; then
        published_text=$(sh "$installer" --print-latest --github-prefix "$proxy_prefix") || {
            echo "cotfea-service: could not read the latest published CotfeaOS release" >&2
            exit 1
        }
    else
        published_text=$(sh "$installer" --print-latest) || {
            echo "cotfea-service: could not read the latest published CotfeaOS release" >&2
            exit 1
        }
    fi
    published=$(norm_ver "$published_text")
    case "$published_text" in
        *'
'*)
            echo "cotfea-service: unexpected release tag: ${published_text}" >&2
            exit 1
            ;;
    esac
    case "$published" in
        [0-9]*) ;;
        *)
            echo "cotfea-service: unexpected release tag: ${published_text}" >&2
            exit 1
            ;;
    esac

    ver_rc=0
    installed=$(installed_version "$pkg") || ver_rc=$?
    case "$ver_rc" in
        0)
            relation=$(pkg_relation "$installed" "$published") || {
                echo "cotfea-service: cannot compare installed ${pkg} ${installed} with published tag ${published_text}" >&2
                echo "cotfea-service: not changing the install, and not restarting." >&2
                exit 1
            }
            ;;
        1)
            installed=
            relation=older
            ;;
        *)
            echo "cotfea-service: cannot read the installed version of ${pkg} (dpkg-query is unavailable)." >&2
            echo "cotfea-service: not changing the install, and not restarting." >&2
            exit 1
            ;;
    esac

    case "$relation" in
        same)
            cat <<EOF
cotfea-service: ${pkg} is already at the latest published release ${published_text}.
cotfea-service: installed version is ${installed}. Leaving the current files in place.
cotfea-service: not reinstalling, and not restarting.
EOF
            return 0
            ;;
        newer)
            cat <<EOF
cotfea-service: installed ${pkg} ${installed} is newer than the latest published release ${published_text}.
cotfea-service: not downgrading, and not restarting.
EOF
            return 0
            ;;
        older) ;;
        *)
            echo "cotfea-service: cannot compare installed ${pkg} with published tag ${published_text}" >&2
            exit 1
            ;;
    esac

    if [ -n "$installed" ]; then
        printf '%s\n' "cotfea-service: installed ${pkg} is ${installed}; latest published release is ${published_text}."
    else
        printf '%s\n' "cotfea-service: ${pkg} is not installed. Installing published release ${published_text}."
    fi
    run_installer "$svc"
    printf '%s\n' "cotfea-service: package install succeeded. Reloading the user manager, then restarting only ${unit}."
    printf '%s\n' "cotfea-service: this does not enable the unit and does not enable linger."
    if [ "$(id -u)" -eq 0 ]; then
        cat >&2 <<EOF
cotfea-service: the package update finished, but this shell is root.
cotfea-service: the user unit was not reloaded or restarted. Run these as the account that owns it:
  cotfea-service daemon-reload
  cotfea-service restart ${svc}
EOF
        exit 1
    fi
    require_systemctl update
    prepare_user_session
    systemctl --user daemon-reload
    systemctl --user restart "$unit"
}

user_systemctl() {
    verb=$1
    refuse_root
    require_systemctl "$verb"
    prepare_user_session
    if [ "$NOW" -eq 1 ]; then
        exec systemctl --user "$verb" --now "$UNIT"
    fi
    if [ "$verb" = status ]; then
        exec systemctl --user status --no-pager "$UNIT"
    fi
    exec systemctl --user "$verb" "$UNIT"
}

if [ $# -ge 1 ] && [ "$1" = update ]; then
    cmd=$1
    shift
else
    refuse_root
    [ $# -ge 1 ] || usage
    cmd=$1
    shift
fi

case "$cmd" in
    daemon-reload)
        if [ $# -ne 0 ]; then
            echo "cotfea-service: daemon-reload reloads the user manager and takes no service name." >&2
            usage
        fi
        require_systemctl daemon-reload
        prepare_user_session
        exec systemctl --user daemon-reload
        ;;
    start)
        parse_service_args 0 "$@"
        user_systemctl "$cmd"
        ;;
    stop)
        parse_service_args 0 "$@"
        user_systemctl "$cmd"
        ;;
    restart)
        parse_service_args 0 "$@"
        user_systemctl "$cmd"
        ;;
    status)
        parse_service_args 0 "$@"
        user_systemctl "$cmd"
        ;;
    enable)
        parse_service_args 1 "$@"
        user_systemctl "$cmd"
        ;;
    disable)
        parse_service_args 1 "$@"
        user_systemctl "$cmd"
        ;;
    run)
        if [ $# -lt 1 ]; then
            echo "cotfea-service: missing service name (server or client)." >&2
            usage
        fi
        svc=$1
        shift
        case "$svc" in
            server|client) ;;
            *)
                echo "cotfea-service: service must be 'server' or 'client'." >&2
                usage
                ;;
        esac
        # A second service name is not a node argument we accept. One process only.
        for arg in "$@"; do
            case "$arg" in
                server|client)
                    echo "cotfea-service: run operates on one service only." >&2
                    usage
                    ;;
            esac
        done
        load_resolver
        node_bin=$(cotfea_resolve_node) || exit 78
        cotfea_export_node_path "$node_bin"
        if [ "$svc" = server ]; then
            exec "$node_bin" "$SERVER_ENTRY" "$@"
        fi
        exec "$node_bin" "$CLIENT_ENTRY" "$@"
        ;;
    update)
        cmd_update "$@"
        ;;
    env)
        if [ $# -ne 1 ]; then
            echo "cotfea-service: env needs exactly one service name." >&2
            usage
        fi
        UNIT=$(unit_for "$1")
        load_resolver
        if node_bin=$(cotfea_resolve_node 2>/dev/null); then
            printf "export COTFEA_NODE='%s'\n" "$node_bin"
        else
            printf '%s\n' '# Node.js >= 18 was not found in this user environment.'
        fi
        printf "export COTFEA_SERVICE='%s'\n" "$UNIT"
        printf "export COTFEA_SYSTEMD='user'\n"
        if [ "$1" = server ]; then
            printf "export COTFEA_CONFIG='%s'\n" "$(resolve_config_path)"
            printf "export COTFEA_DATA_DIR='%s'\n" "$(resolve_data_dir)"
            printf "export COTFEA_SERVER_ENTRY='%s'\n" "$SERVER_ENTRY"
            printf '%s\n' '# dataDir inside the config file overrides COTFEA_DATA_DIR when set.'
        else
            printf "export COTFEA_CLIENT_ENTRY='%s'\n" "$CLIENT_ENTRY"
            printf "export COTFEA_CLIENT_ROOT='%s'\n" "${COTFEA_CLIENT_ROOT:-/usr/share/cotfea-client}"
        fi
        ;;
    *)
        usage
        ;;
esac
