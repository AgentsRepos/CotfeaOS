#!/bin/sh
# cotfea-service -- operator helper for the cotfea-server systemd unit.
#
#   run             foreground: exec the Node API, no fork (invoked by ExecStart)
#   start           systemctl start   cotfea-server.service
#   stop            systemctl stop    cotfea-server.service
#   restart         systemctl restart cotfea-server.service
#   status          systemctl status  cotfea-server.service
#   daemon-reload   systemctl daemon-reload
#   env             emit export statements for the COTFEA_* environment and
#                   the config/data paths (usage: eval "$(cotfea-service env)")
#
# Node is an EXTERNAL runtime dependency (>= 18). Its path is resolved from
# PATH at run time; this script neither vendors nor hardcodes a Node build.
set -e

SERVICE="cotfea-server.service"
SERVER_ENTRY="/usr/lib/cotfea-server/server.mjs"
CONFIG_FILE="/etc/cotfea/config.json"
DATA_DIR="/var/lib/cotfea"

usage() {
    cat >&2 <<'EOF'
Usage: cotfea-service <command> [args...]

Commands:
  run                     Run the API in the foreground (used by systemd ExecStart)
  start                   systemctl start cotfea-server.service
  stop                    systemctl stop cotfea-server.service
  restart                 systemctl restart cotfea-server.service
  status                  systemctl status cotfea-server.service
  daemon-reload           systemctl daemon-reload
  env                     Emit exported COTFEA_* variables and config/data paths
EOF
    exit 2
}

require_systemctl() {
    if ! command -v systemctl >/dev/null 2>&1; then
        echo "cotfea-service: systemctl not found; '$1' requires systemd" >&2
        exit 1
    fi
}

resolve_node() {
    if command -v node >/dev/null 2>&1; then
        command -v node
    elif [ -x /usr/bin/nodejs ]; then
        echo /usr/bin/nodejs
    else
        echo "cotfea-service: node (>= 18) not found in PATH" >&2
        exit 127
    fi
}

[ $# -ge 1 ] || usage
cmd="$1"
shift

case "$cmd" in
    run)
        node_bin="$(resolve_node)"
        : "${COTFEA_CONFIG:=$CONFIG_FILE}"
        : "${COTFEA_DATA_DIR:=$DATA_DIR}"
        export COTFEA_CONFIG COTFEA_DATA_DIR
        # Foreground, no fork: PID 1 of the systemd service is the Node process,
        # so WS/PTY children are tracked and killed cleanly on stop.
        exec "$node_bin" "$SERVER_ENTRY" "$@"
        ;;
    start)
        require_systemctl start
        exec systemctl start "$SERVICE" "$@"
        ;;
    stop)
        require_systemctl stop
        exec systemctl stop "$SERVICE" "$@"
        ;;
    restart)
        require_systemctl restart
        exec systemctl restart "$SERVICE" "$@"
        ;;
    status)
        require_systemctl status
        exec systemctl status --no-pager "$SERVICE" "$@"
        ;;
    daemon-reload)
        require_systemctl daemon-reload
        exec systemctl daemon-reload "$@"
        ;;
    env)
        # "Inject" = emit export statements so callers can source the exact
        # environment the unit uses: eval "$(cotfea-service env)"
        printf "export COTFEA_CONFIG='%s'\n" "${COTFEA_CONFIG:-$CONFIG_FILE}"
        printf "export COTFEA_DATA_DIR='%s'\n" "${COTFEA_DATA_DIR:-$DATA_DIR}"
        printf "export COTFEA_SERVICE='%s'\n" "$SERVICE"
        printf "export COTFEA_SERVER_ENTRY='%s'\n" "$SERVER_ENTRY"
        # Diagnostics: list every COTFEA_* override already in the environment.
        env | grep '^COTFEA_' | sort || true
        ;;
    *)
        usage
        ;;
esac
