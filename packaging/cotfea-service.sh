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
#
# Every start/stop/restart/status/enable/disable/run/env names exactly one
# of: server, client. Omitting the name is an error. Naming both is an error.
# daemon-reload reloads this user's systemd manager and takes no service name.
#
# Always systemctl --user. Root is refused. This script does not enable linger
# and does not use sudo.
# Exit 78 when uid is 0 (units set RestartPreventExitStatus=78).
set -e

SERVER_UNIT="cotfea-server.service"
CLIENT_UNIT="cotfea-client.service"
SERVER_ENTRY="/usr/lib/cotfea-server/server.mjs"
CLIENT_ENTRY="/usr/lib/cotfea-client/serve.mjs"

usage() {
    cat >&2 <<'EOF'
Usage: cotfea-service <command> <server|client> [--now]
       cotfea-service daemon-reload

One command operates on one service. It never starts, stops, restarts,
enables, or disables both units together. Omitting the service name is an error.

  start <server|client>           systemctl --user start
  stop <server|client>            systemctl --user stop
  restart <server|client>         systemctl --user restart
  status <server|client>          systemctl --user status
  enable <server|client> [--now]  systemctl --user enable [--now]
  disable <server|client> [--now] systemctl --user disable [--now]
  env <server|client>             print paths for that one service
  run <server|client>             foreground (systemd ExecStart only)
  daemon-reload                   systemctl --user daemon-reload

Do not prefix these commands with sudo. Root is refused.
This script does not run loginctl enable-linger.
一条命令只操作一个服务。省略服务名会报错，不会默认操作两个。
EOF
    exit 2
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

refuse_root
[ $# -ge 1 ] || usage
cmd=$1
shift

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
