#!/bin/sh
# cotfea-service -- operator helper for the cotfea-server user unit.
#
# The process identity is whoever runs these commands. It is not root, and it
# is not "whoever ran the installer". start/stop/restart/status/daemon-reload
# talk to that user's systemd manager (`systemctl --user`) only.
#
#   run             foreground: exec the Node API, no fork (invoked by ExecStart)
#   start           systemctl --user start   cotfea-server.service
#   stop            systemctl --user stop    cotfea-server.service
#   restart         systemctl --user restart cotfea-server.service
#   status          systemctl --user status  cotfea-server.service
#   daemon-reload   systemctl --user daemon-reload
#   env             emit export statements for the resolved per-user paths
#                   (usage: eval "$(cotfea-service env)")
#
# Config and data follow the user who starts the service:
#   $XDG_CONFIG_HOME/cotfea/config.json   (default ~/.config/cotfea/config.json)
#   $XDG_STATE_HOME/cotfea                (default ~/.local/state/cotfea)
# systemd's CONFIGURATION_DIRECTORY / STATE_DIRECTORY win over those defaults
# when the user unit set ConfigurationDirectory= and StateDirectory=.
# A dataDir key inside the config file still overrides the data directory.
#
# Node is an EXTERNAL runtime dependency (>= 18). Its path is resolved from
# PATH at run time; this script neither vendors nor hardcodes a Node build.
# Exit 78 when uid is 0 (the user unit sets RestartPreventExitStatus=78).
set -e

SERVICE="cotfea-server.service"
SERVER_ENTRY="/usr/lib/cotfea-server/server.mjs"

usage() {
    cat >&2 <<'EOF'
Usage: cotfea-service <command> [args...]

Commands (always the calling user's systemd manager, never the system one):
  run                     Run the API in the foreground (used by systemd ExecStart)
  start                   systemctl --user start cotfea-server.service
  stop                    systemctl --user stop cotfea-server.service
  restart                 systemctl --user restart cotfea-server.service
  status                  systemctl --user status cotfea-server.service
  daemon-reload           systemctl --user daemon-reload
  env                     Emit exported per-user config and data paths

Do not prefix these commands with sudo. Root is refused.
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

# Same order as apps/server/src/config.ts, except a dataDir key inside the
# config file is applied by the server and is not re-read here.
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

load_resolver() {
    if [ -n "${COTFEA_RESOLVE_NODE:-}" ]; then
        # shellcheck disable=SC1090
        . "$COTFEA_RESOLVE_NODE"
        return 0
    fi
    if [ -f /usr/lib/cotfea-server/resolve-node.sh ]; then
        # shellcheck disable=SC1091
        . /usr/lib/cotfea-server/resolve-node.sh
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

[ $# -ge 1 ] || usage
cmd="$1"
shift

case "$cmd" in
    run)
        refuse_root
        load_resolver
        node_bin=$(cotfea_resolve_node) || exit 78
        cotfea_export_node_path "$node_bin"
        # Do not invent COTFEA_CONFIG or COTFEA_DATA_DIR. The server resolves
        # XDG and systemd's StateDirectory / ConfigurationDirectory itself.
        # Foreground, no fork: PID 1 of the user service is the Node process,
        # so WS/PTY children are tracked and killed cleanly on stop.
        exec "$node_bin" "$SERVER_ENTRY" "$@"
        ;;
    start)
        refuse_root
        require_systemctl start
        prepare_user_session
        exec systemctl --user start "$SERVICE" "$@"
        ;;
    stop)
        refuse_root
        require_systemctl stop
        prepare_user_session
        exec systemctl --user stop "$SERVICE" "$@"
        ;;
    restart)
        refuse_root
        require_systemctl restart
        prepare_user_session
        exec systemctl --user restart "$SERVICE" "$@"
        ;;
    status)
        refuse_root
        require_systemctl status
        prepare_user_session
        exec systemctl --user status --no-pager "$SERVICE" "$@"
        ;;
    daemon-reload)
        refuse_root
        require_systemctl daemon-reload
        prepare_user_session
        exec systemctl --user daemon-reload "$@"
        ;;
    env)
        refuse_root
        load_resolver
        config_path="$(resolve_config_path)"
        data_dir="$(resolve_data_dir)"
        printf "export COTFEA_CONFIG='%s'\n" "$config_path"
        printf "export COTFEA_DATA_DIR='%s'\n" "$data_dir"
        printf "export COTFEA_SERVICE='%s'\n" "$SERVICE"
        printf "export COTFEA_SERVER_ENTRY='%s'\n" "$SERVER_ENTRY"
        printf "export COTFEA_SYSTEMD='user'\n"
        if node_bin=$(cotfea_resolve_node 2>/dev/null); then
            printf "export COTFEA_NODE='%s'\n" "$node_bin"
        else
            printf '%s\n' '# Node.js >= 18 was not found in this user environment.'
        fi
        printf '%s\n' '# dataDir inside the config file overrides COTFEA_DATA_DIR when set.'
        ;;
    *)
        usage
        ;;
esac
