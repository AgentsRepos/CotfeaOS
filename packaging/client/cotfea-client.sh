#!/bin/sh
# Start the CotfeaOS static client as the calling user.
# systemd user unit ExecStart points here. The first token is this absolute
# path; node itself is resolved for the user who ran systemctl --user,
# including nvm/fnm/volta/asdf/n, and is not taken from root's PATH.
set -e

if [ "$(id -u)" -eq 0 ]; then
    echo "cotfea-client: refusing to run as root. Use systemctl --user as a normal user." >&2
    exit 78
fi

if [ -n "${COTFEA_RESOLVE_NODE:-}" ]; then
    # shellcheck disable=SC1090
    . "$COTFEA_RESOLVE_NODE"
elif [ -f /usr/lib/cotfea-client/resolve-node.sh ]; then
    # shellcheck disable=SC1091
    . /usr/lib/cotfea-client/resolve-node.sh
else
    echo "cotfea-client: missing resolve-node.sh" >&2
    exit 78
fi

node_bin=$(cotfea_resolve_node) || exit 78
cotfea_export_node_path "$node_bin"
exec "$node_bin" /usr/lib/cotfea-client/serve.mjs "$@"
