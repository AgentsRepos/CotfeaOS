English · [简体中文](README.zh-CN.md)

# @cotfea/server

CotfeaOS API server. It exposes **only `/api/*`**, listens on
**`127.0.0.1:8081`** by default and **does not host any front-end assets**.
The Vue3 client is a separate package (`cotfea-client`, port 8080) and calls
this service cross-origin with `Authorization: Bearer <token>`.

> **Security warning:** logging in grants real shell command execution on this
> host. The shell runs as the non-root Linux user who started this service with
> `systemctl --user`, with no
> sandbox, no account mapping and no sudo wrapper. Keep the service on
> loopback, terminate TLS at your reverse proxy, and treat the token as a
> long-lived credential.

## Stack

| Item | Choice |
|---|---|
| Runtime | Node.js **>= 18**, an **external** dependency of the user who runs `systemctl --user` (PATH, nvm, fnm, volta, asdf, nodenv, n, or mise). Not a deb `Depends`, not vendored, no Node release is pinned, no executable path is hardcoded |
| Framework | Hono on Node + TypeScript (`hono`, `@hono/node-server` 1.x, `@hono/node-ws`). Previous selection: Fastify 4. Adapter 2.x is not used because it requires Node ≥ 20 |
| Build | esbuild bundles everything into a single `dist/server.mjs` |
| Accounts | Pure-JS atomic JSON files (no SQLite / `node:sqlite` / `better-sqlite3`) |
| Passwords | `node:crypto.scrypt`, random 16 B salt, N=16384/r=8/p=1, `scrypt$salt$hash`, `timingSafeEqual` |
| Tokens | `randomBytes(32)`, long-lived, no expiry/refresh; server stores only the **SHA-256 fingerprint** |
| Terminal | `node-pty` + `@hono/node-ws` (`ws`) |

## Commands

```sh
npm install
npm run typecheck     # tsc --noEmit
npm run build         # node build.mjs -> dist/server.mjs (+ dist/index.mjs alias)
npm test              # node --test test/store.test.mjs test/auth.test.mjs
node dist/server.mjs  # foreground; systemd calls this via cotfea-service run server
```

`dist/index.mjs` is a byte-identical alias of `dist/server.mjs`, kept for
packaging scripts that call this bundle `index.mjs` (decisions.md §3). It is
the same single bundle, not a second build.

The development machine cannot spawn external processes, so builds/tests are
**not executed locally**; CI is the only real verification entry point.

## Configuration

`$XDG_CONFIG_HOME/cotfea/config.json` (default `~/.config/cotfea/config.json`),
created on first start for the user who launched the service. Override the path
with `COTFEA_CONFIG`. An example without a data directory is shipped at
`/usr/lib/cotfea-server/config.example.json`:

```json
{
  "host": "127.0.0.1",
  "port": 8081,
  "terminal": { "shell": "bash" }
}
```

`terminal.shell` is fixed at `bash` by default and is configurable only in this
file — the UI exposes no shell selector. `host` defaults to loopback; exposing
the service to a network is the operator's reverse-proxy decision, never
`0.0.0.0` by default. `dataDir` may be set in the file; otherwise the state
directory below is used.

## Data directory (`$XDG_STATE_HOME/cotfea`, default `~/.local/state/cotfea`)

| File | Content |
|---|---|
| `accounts.json` | `{initialized, users[]}` — one administrator, scrypt hash only |
| `sessions.json` | token **SHA-256 fingerprint** → user id; no plaintext, no expiry |
| `origins.json` | the single locked Origin whitelist entry |
| `init.lock` | `O_EXCL` setup concurrency guard (created and removed atomically) |

Every write goes to `<file>.tmp.<pid>` → `fsync` → `renameSync`, so a single
atomic rename is the whole transaction. Setup additionally takes `init.lock`
via `O_EXCL`, re-checks `initialized` before writing, then releases it; the
second concurrent request receives `409 ALREADY_INITIALIZED`.

## First-run order (important)

The Origin whitelist is registered **once**, from the very first successful
`POST /api/_core/v1/setup/admin` request (decision 21). Therefore:

1. Install and start both services.
2. **On the host itself**, open the client and complete the initial setup.
3. Only afterwards configure a reverse proxy to expose the service.

If a proxy is configured first, whichever Origin reaches setup first gets
locked in. No CORS file ever needs manual editing; the Bearer token remains
the real authorization boundary.

## API contract (base `/api/_core/v1`)

All responses are `{ok:true,data}` or `{ok:false,error:{code,message}}`
(OPTIONS preflight is the sole exception: `204`, no body).

| API | Method | Auth | Result |
|---|---|---|---|
| `/setup/status` | GET | public | `{initialized,serverVersion,apiVersion,minClientVersion}` |
| `/setup/admin` | POST | public (first run) | `{user,token}` + Origin registration |
| `/auth/login` | POST | credentials | `{user,token}` |
| `/auth/logout` | POST | Bearer | deletes the token fingerprint |
| `/auth/me` | GET | Bearer | `{user}` |
| `/apps` | GET | Bearer | terminal active + 4 placeholders |
| `/meta` | GET | public | versions + terminal capabilities |
| `/api/terminal/v1/ws` | GET (Upgrade) | first-frame auth | terminal stream |

> **Version fields are informational only (decision 25).** `serverVersion`,
> `apiVersion` and `minClientVersion` are returned as an architecture
> reservation; no server-side compatibility gate, extra version request header
> or rejection branch exists in this release. No AC-1~21 item requires a gate,
> the `apiVersion` minor span is an open follow-up (decisions.md §6), and the
> delivery-plan §7 "gate" wording is a risk-mitigation direction rather than a
> current implementation item. Software versions are unified as `0.2.2`;
> `v3.1` is the requirements baseline number, not a software version.

Status semantics: `401` missing/invalid token (and the shared
`BAD_CREDENTIALS` wording for both wrong password and unknown username),
`403` Origin not in the whitelist, `409` state conflict
(`ALREADY_INITIALIZED` / `NOT_INITIALIZED`), `400` invalid body,
`422 WEAK_PASSWORD` (minimum 8 characters).

**Uninitialized window**: only `/setup/status`, `/setup/admin` and `/meta` are
reachable; all other `/api/*` paths — including the WS Upgrade — are rejected.
`OPTIONS` preflight is allowed from any Origin in that window; after setup it
is subject to the whitelist. Preflight advertises `GET, POST, OPTIONS` and
`Authorization, Content-Type`; every response carries `Vary: Origin`.

## Terminal WebSocket protocol

Endpoint: `/api/terminal/v1/ws`. **The URL and query contain no credentials** —
no Bearer token, no `?ticket=`, no one-time ticket, and there is deliberately
**no** `/api/terminal/v1/session` endpoint (decision 20).

Frames are JSON strings:

| Direction | Frame | Meaning |
|---|---|---|
| client → server | `{"type":"auth","token":"…","serverId":"…","cols":80,"rows":24}` | **must be the first frame** |
| server → client | `{"type":"ready","serverId":"…"}` | PTY spawned (after successful auth); `serverId` echoed for client-side keying |
| client → server | `{"type":"input","data":"…"}` | keystrokes |
| client → server | `{"type":"resize","cols":…,"rows":…}` | xterm resize |
| server → client | `{"type":"output","data":"…"}` | real shell output |
| server → client | `{"type":"error","message":"…"}` | e.g. unsupported Node ABI |

If the first frame fails authentication the socket is closed immediately:
**no PTY is created and no shell output is emitted**. Tokens are never logged.
`serverId` is a client-side keying / architecture reservation for multiple
servers — this build connects to exactly one server, so the server does not
route by it and hardcodes no remote address.

**Closing the window kills the PTY**: on WS `close`/`error` the server calls
`pty.kill()` and `process.kill(-pid, 'SIGKILL')` on the whole process group.
A missed WS ping/pong (connection liveness detection, decision 22) takes the
same immediate kill path. There is no idle timeout, no grace period and no
fallback reaper thread.

Not implemented in this release (by decision): command allow/deny lists,
command audit logs, idle-timeout reaping and a concurrent PTY limit.

## node-pty ABI layout

`node-pty` is **not** based on N-API; its addon is bound to
`process.versions.modules`. CI prebuilds addons for Node 18/20/22/26 ×
amd64/arm64 (ABI 108/115/127/147) and the deb installs them at:

```
/usr/lib/cotfea-server/pty/<abi>-linux-<arch>/pty.node
```

The runtime selects the directory from `process.versions.modules` and the
machine architecture. The deb / CI name directories with Debian arch names
(`amd64` / `arm64`), while Node's `process.arch` reports `x64` / `arm64`; the
loader probes the Debian name first, then the raw Node value, so either layout
works. A Node version outside the compiled matrix causes an explicit terminal
error; **addons are never compiled on the target host**.

Known runtime prerequisite: Debian 12's `nodejs` (18.19.0) satisfies `>= 18`;
Ubuntu 22.04's official `nodejs` (12.22.9) does **not** — use NodeSource or
Ubuntu 24.04. This is an external runtime prerequisite, not a CotfeaOS
configuration step.

## License

MIT.
