# @cotfea/terminal

English · [简体中文](README.zh-CN.md)

The first real CotfeaOS component and the **client-side half of the two-sided
component-contract reference implementation**. It renders an xterm.js window that
talks to a real shell over a WebSocket. The server-side PTY/WS endpoint lives in
`@cotfea/server`; this project contains only the browser side.

> Security: logging in to CotfeaOS grants a **real shell on the server host**,
> running as the non-root user who started the server with `systemctl --user`. The application
> administrator account is used only for login authorization; it is not mapped to
> a Linux account. There is no sandbox, no sudo wrapper and no account mapping.

## Manifest (`manifest.json`)

| Field | Value / meaning |
| --- | --- |
| `id` | `terminal` |
| `name` | `{ en, zh-CN }` localized names |
| `version` / `icon` | component version, glyph key used by the client |
| `entry` | `/apps/terminal/index.js` — runtime ESM bundle URL |
| `route` | `/apps/terminal` (metadata only, no router this release) |
| `apiNamespace` | `terminal` |
| `backend` | `/api/terminal/v1`; WS endpoint is `${backend}/ws` |
| `permissions` | `["terminal:rw"]` |
| `status` / `kind` | `active` / `window` |
| `window` | `defaultWidth`, `defaultHeight`, `defaultX`, `defaultY`, `maximizable`, `minimizable`, `singleton:false` (multi-open) |

The client registers this manifest at build time (`apps/client/src/apps-registry.ts`)
and loads `entry` with a runtime `import()`. Deploy `dist/index.js` and
`manifest.json` to `<static-root>/apps/terminal/`.

## Component contract

```ts
mount(el: HTMLElement, ctx: ComponentContext): void
unmount(windowId?: string): void   // omitting the id unmounts all instances
```

Each window gets its own Vue app keyed by `ctx.window.id`, so repeated clicks on
the terminal icon create independent instances (AC-12). `ctx` provides:

- `ctx.window` — **read-only** `{ id, state, maximize, restore, minimize,
  close, onStateChange }`. The component uses only `state` and `onStateChange`
  to re-fit xterm after maximize / Dock restore; it never manages stacking,
  focus, geometry or z-index (those belong to the client's WindowManager).
- `ctx.serverId` — the key of the currently selected server.
- `ctx.serverBaseUrl` — the normalized server origin, used to build the WS URL.
- `ctx.getToken()` — the current serverId-keyed long-lived Bearer token, used
  **only** for the WS first-frame authentication message.
- `ctx.fetchApi()` — serverId-bound, auto-attaches the Bearer header (unused by
  the terminal, which communicates over WS).

`serverBaseUrl` / `getToken()` are two read-only additions to the minimal
`ctx`: they are required to build a credential-free WS URL and to authenticate
with a first-frame message. Neither allows the component to set window state.

## WebSocket protocol

Endpoint: `/api/terminal/v1/ws` — **the URL and query string contain no
credential whatsoever** (no Bearer token, no one-time credential, no `/session`
endpoint). Browser WebSocket cannot set custom headers, so authentication is a
first-frame JSON message:

```
client -> server  (FIRST frame, immediately after open)
  {"type":"auth","token":"<Bearer token>","serverId":"...","cols":80,"rows":24}

server -> client
  {"type":"ready","serverId":"..."}       token valid, PTY spawned (serverId echo, ignored)
  {"type":"output","data":"<PTY output>"}
  {"type":"error","message":"..."}         PTY unavailable etc., then closes

An invalid token produces NO frame at all: the server simply closes the socket
without creating a PTY and without any shell output (AC-19). `auth-error` /
`exit` frames are tolerated for compatibility with other implementations.

client -> server  (after auth)
  {"type":"input","data":"<keystrokes>"}
  {"type":"resize","cols":N,"rows":M}
```

The server validates the auth frame **before** spawning a shell; a failed
authentication closes the WS with no PTY and no shell output (AC-19). Connection
liveness uses WS protocol-level ping/pong (the browser answers automatically);
this client has no reconnect, no idle timeout and no fallback cleanup thread.

## Lifecycle

- **Close window -> kill PTY**: `unmount()` -> `dispose()` -> `conn.close()`.
  The server kills the entire PTY process group on WS close / error, so no
  orphan processes remain. A page refresh or network loss has the same effect.
- **Minimize does NOT kill anything**: the client's `v-show` keeps this component
  mounted, so the xterm.js instance and the WS connection survive; the Dock
  restores the window to its previous state. Only `closed` triggers `unmount()`.
- **Server switch / logout**: the client closes every window, which closes
  every WS; sessions are never reused across servers.

## Build

```sh
pnpm install
pnpm build       # vite build (lib mode) -> dist/index.js, one self-contained ESM
pnpm typecheck   # vue-tsc --noEmit
```

The bundle includes Vue, xterm.js and the FitAddon (nothing is external), and
injects the xterm stylesheet at runtime, so no import map and no extra CSS file
are needed and the CSP `script-src 'self'` stays satisfied.

## Explicitly out of scope this release

Command allow/deny lists, command audit logging, idle-timeout recycling,
concurrent PTY limits, and a shell selector UI. The shell is fixed to `bash`
(changeable through the starting user's `~/.config/cotfea/config.json`, never in the UI).
Window layout persistence across reloads is also a later enhancement.
