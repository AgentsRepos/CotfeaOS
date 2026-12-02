# Resolve a Node.js >= 18 binary for the user who is starting CotfeaOS.
# Source this file; it does not execute anything on its own.
#
# Installation does not look at Node. systemd --user does not load the
# user's interactive shell PATH, so nvm/fnm/volta/asdf/n installs under
# $HOME are searched here. root's PATH is never consulted, because this
# runs as the account that invoked systemctl --user.
#
# Order:
#   1. COTFEA_NODE, if the operator set it (no fallback when it is unusable)
#   2. the version manager's selected default (nvm, fnm, volta, asdf, nodenv, n)
#   3. the newest nvm or fnm install that is still >= 18
#   4. node on PATH, then /usr/local/bin and /usr/bin, when it is >= 18
# A system node must not hide the user's own nvm/fnm install. systemd --user
# puts /usr/local/bin on PATH even when the interactive shell uses nvm.

node_ok() {
    bin=$1
    [ -n "$bin" ] && [ -x "$bin" ] || return 1
    major=$("$bin" -p 'process.versions.node.split(".")[0]' 2>/dev/null) || return 1
    case "$major" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ "$major" -ge 18 ] || return 1
    return 0
}

try_bin() {
    if node_ok "$1"; then
        printf '%s\n' "$1"
        return 0
    fi
    return 1
}

node_version_of() {
    "$1" -p 'process.versions.node' 2>/dev/null
}

pick_newest() {
    best=
    best_ver=
    for bin in "$@"; do
        node_ok "$bin" || continue
        ver=$(node_version_of "$bin") || continue
        if [ -z "$best" ]; then
            best=$bin
            best_ver=$ver
            continue
        fi
        top=$(printf '%s\n%s\n' "$best_ver" "$ver" | sort -V | tail -n 1)
        if [ "$top" = "$ver" ] && [ "$ver" != "$best_ver" ]; then
            best=$bin
            best_ver=$ver
        fi
    done
    [ -n "$best" ] || return 1
    printf '%s\n' "$best"
}

nvm_dir() {
    if [ -n "${NVM_DIR:-}" ] && [ -d "$NVM_DIR" ]; then
        printf '%s\n' "$NVM_DIR"
        return 0
    fi
    if [ -n "${HOME:-}" ] && [ -d "$HOME/.nvm" ]; then
        printf '%s\n' "$HOME/.nvm"
        return 0
    fi
    return 1
}

nvm_alias_node() {
    dir=$(nvm_dir) || return 1
    name=default
    i=0
    while [ "$i" -lt 6 ]; do
        alias_file="$dir/alias/$name"
        [ -f "$alias_file" ] || return 1
        target=$(tr -d '[:space:]' < "$alias_file")
        [ -n "$target" ] || return 1
        case "$target" in
            v[0-9]*)
                if try_bin "$dir/versions/node/$target/bin/node"; then
                    return 0
                fi
                return 1
                ;;
            [0-9]*)
                exact="$dir/versions/node/v$target/bin/node"
                if [ -x "$exact" ] && try_bin "$exact"; then
                    return 0
                fi
                # shellcheck disable=SC2086
                if pick_newest "$dir"/versions/node/v"$target".*/bin/node; then
                    return 0
                fi
                return 1
                ;;
            *)
                name=$target
                ;;
        esac
        i=$((i + 1))
    done
    return 1
}

fnm_dir() {
    if [ -n "${FNM_DIR:-}" ] && [ -d "$FNM_DIR" ]; then
        printf '%s\n' "$FNM_DIR"
        return 0
    fi
    if [ -n "${HOME:-}" ] && [ -d "$HOME/.local/share/fnm" ]; then
        printf '%s\n' "$HOME/.local/share/fnm"
        return 0
    fi
    if [ -n "${HOME:-}" ] && [ -d "$HOME/.fnm" ]; then
        printf '%s\n' "$HOME/.fnm"
        return 0
    fi
    return 1
}

fnm_default_node() {
    dir=$(fnm_dir) || return 1
    try_bin "$dir/aliases/default/bin/node"
}

volta_node() {
    if [ -n "${VOLTA_HOME:-}" ]; then
        try_bin "$VOLTA_HOME/bin/node" && return 0
    fi
    if [ -n "${HOME:-}" ]; then
        try_bin "$HOME/.volta/bin/node" && return 0
    fi
    return 1
}

asdf_node() {
    if [ -n "${ASDF_DIR:-}" ]; then
        try_bin "$ASDF_DIR/shims/node" && return 0
    fi
    if [ -n "${HOME:-}" ]; then
        try_bin "$HOME/.asdf/shims/node" && return 0
    fi
    return 1
}

nodenv_node() {
    if [ -n "${NODENV_ROOT:-}" ]; then
        try_bin "$NODENV_ROOT/shims/node" && return 0
    fi
    if [ -n "${HOME:-}" ]; then
        try_bin "$HOME/.nodenv/shims/node" && return 0
    fi
    return 1
}

n_prefix_node() {
    if [ -n "${N_PREFIX:-}" ]; then
        try_bin "$N_PREFIX/bin/node" && return 0
    fi
    if [ -n "${HOME:-}" ]; then
        try_bin "$HOME/n/bin/node" && return 0
    fi
    return 1
}

path_node() {
    found=$(command -v node 2>/dev/null) || true
    if [ -n "$found" ]; then
        try_bin "$found" && return 0
    fi
    try_bin /usr/local/bin/node && return 0
    try_bin /usr/bin/node && return 0
    try_bin /usr/bin/nodejs && return 0
    return 1
}

newest_managed_node() {
    if dir=$(nvm_dir); then
        # shellcheck disable=SC2086
        if pick_newest "$dir"/versions/node/*/bin/node; then
            return 0
        fi
    fi
    if dir=$(fnm_dir); then
        # shellcheck disable=SC2086
        if pick_newest "$dir"/node-versions/*/installation/bin/node; then
            return 0
        fi
    fi
    return 1
}

cotfea_resolve_node() {
    if [ -n "${COTFEA_NODE:-}" ]; then
        if try_bin "$COTFEA_NODE"; then
            return 0
        fi
        echo "cotfea: COTFEA_NODE is not an executable Node.js >= 18: $COTFEA_NODE" >&2
        return 1
    fi
    nvm_alias_node && return 0
    fnm_default_node && return 0
    volta_node && return 0
    asdf_node && return 0
    nodenv_node && return 0
    n_prefix_node && return 0
    newest_managed_node && return 0
    path_node && return 0
    echo "cotfea: Node.js >= 18 was not found for this user." >&2
    echo "cotfea: installation does not need Node. The account that runs systemctl --user must have it on PATH or via nvm, fnm, volta, asdf, nodenv, or n." >&2
    echo "cotfea: root's PATH is not used. Set COTFEA_NODE to an absolute path if it lives somewhere else." >&2
    return 1
}

cotfea_export_node_path() {
    bindir=$(dirname "$1")
    case ":${PATH:-}:" in
        *":$bindir:"*) ;;
        *)
            PATH="$bindir${PATH:+:$PATH}"
            export PATH
            ;;
    esac
}
