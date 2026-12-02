# @cotfea/client

English · [简体中文](README.zh-CN.md)

The CotfeaOS Web desktop shell. This package is a **pure static Vue 3 SPA plus a
tiny Node static file server**. It contains no business logic and no account
storage: accounts, sessions and terminal PTYs all live in `@cotfea/server`
(`cotfea-server.deb`, API only, bound to `127.0.0.1:8081` by default). The browser
loads the client from `:8080` and calls the server API **cross-origin**.

## What ships here

| Concern | Where |
| --- | --- |
| Setup / Login / Desktop views | `src/views/` |
| Framework-level WindowManager | `src/window-manager/`, `src/stores/window.ts` |
| serverId-keyed connections, credentials, `fetchApi` | `src/connection/` |
| Component manifest registry | `src/apps-registry.ts` |
| Static server (`:8080`, CSP, SPA fallback) | `serve.mjs` |

## Zero-configuration first run

After installing both packages and starting both services, the only manual input is
**typing the server address once on the page**. No config file, no CORS allowlist
file, no proxy setup:

1. Open `http://<host>:8080/`. Enter the server base URL (for example
   `http://127.0.0.1:8081`). It is stored locally, keyed by `serverId`.
2. The shell probes `GET /api/_core/v1/setup/status`. If `initialized` is false it
   routes to `/setup` to create the administrator on **that** server.
3. Log in with that account. A long-lived Bearer token is returned and stored for
   that `serverId`; it is sent in the `Authorization` header, never in a URL.
4. Land on the desktop. Reloading keeps the session (token has no expiry and no
   refresh). Logout clears the credential for that `serverId` and returns to login.

Complete the very first setup **on the local machine before exposing the server
through a reverse proxy**: the first `POST /setup/admin` registers the request
Origin as the server's only allowlisted Origin.

## Complete desktop window system

The framework owns all window state in a single Pinia registry
(`src/stores/window.ts`). Components receive a read-only `ctx.window` and never
manage stacking, focus, geometry or z-index themselves.

- **Multiple instances**: the registry holds one entry per `windowId`; clicking
  the terminal icon repeatedly creates a fresh instance (AC-12).
- **Dragging**: `pointerdown` on the titlebar starts a drag. During the drag only
  the DOM `transform: translate3d(...)` changes, throttled with
  `requestAnimationFrame`; **no per-frame Pinia writes**. On `pointerup` the final
  `x/y` is committed to the registry once.
- **Stacking / focus**: WindowManager keeps `activeId` and a monotonically
  increasing `nextZ`. Clicking any window (or restoring from the dock) raises it
  and marks it active; the active titlebar, border and shadow are visibly
  distinct.
- **Titlebar buttons**: maximize fills the desktop stage and snapshots `prevRect`;
  restore returns to that rect. Minimize hides with `v-show` while **keeping the
  component instance alive** (an xterm.js instance and its WebSocket stay open)
  and snapshots `prevState`. Only `close` removes the entry from the registry and
  calls `unmount()`.
- **Dock / taskbar restore**: the bottom dock lists every non-`closed` window.
  Clicking a minimized item restores its `prevState` / `prevRect` and raises it
  **without creating a new instance**; clicking the already-focused window
  minimizes it again.
- Four-state machine: `normal ↔ maximized`, `normal|maximized → minimized`,
  `any → closed` (`src/window-manager/state-machine.ts`). The registry is
  **in-memory only**; window layout persistence across reloads is a later
  enhancement, not part of this release.

## Connection layer and credentials

`src/connection/registry.ts` stores a map of connections in `localStorage`, keyed
by `serverId` (the normalized server base URL; the `://`, path, query and
fragment are rejected during normalization). There is exactly one active
`serverId` pointer for this release — no server list / switch UI, no SSO — but
**no hardcoded address and no global singleton token**: tokens are always read
back through `getToken(serverId)` per request. `src/connection/api.ts` builds
`base /api/_core/v1 + path`, attaches `Authorization: Bearer <token>`, and on
`401` clears that `serverId`'s credential and routes to login; `403` and `409`
raise a typed error with an explicit message.

## Component contract

`apps/terminal` is the first real component. `src/apps-registry.ts` registers
its `manifest.json` statically (Vite inlines the JSON at build time) and loads the
component bundle at runtime through `import(entry)`. A component exports
`mount(el, ctx)` / `unmount()`; `ctx.window` exposes `{ id, state, maximize,
restore, minimize, close, onStateChange }`, plus `ctx.fetchApi()` (bound to the
active `serverId`, auto-attaching Bearer) and `ctx.serverId`. Deploy the terminal
bundle to `<static-root>/apps/terminal/index.js` with its `manifest.json` beside
it; that path matches the manifest's `entry` field.

## Scripts

| Command | Effect |
| --- | --- |
| `pnpm build` | `vite build` -> `dist/` (static SPA) |
| `pnpm typecheck` | `vue-tsc --noEmit` |
| `pnpm dev` | Vite dev server (still no `/api/*` proxy — cross-origin by design) |

## Static server and CSP

`serve.mjs` uses only Node's built-in `http` module. It serves the static root
(default `/usr/share/cotfea-client`, override with `COTFEA_CLIENT_ROOT`), applies
correct MIME types, SPA fallback, path-traversal protection and security headers
on `:8080` (override with `COTFEA_CLIENT_PORT` / `COTFEA_CLIENT_HOST`). It has
**no business logic and does not proxy `/api/*`** — those requests are answered
with `404` locally, and the browser talks to the server directly.

`Content-Security-Policy` uses `script-src 'self'` (no inline scripts, no eval) to
mitigate XSS. Because the server address is entered by the user at runtime,
`connect-src` allows `http: https: ws: wss:` by default so any server address
works with zero configuration; set `COTFEA_SERVER_ORIGINS` (comma-separated
origins) to tighten it to known servers in production.

## Security notes

- The Bearer token is a **long-lived credential**: no expiry, no refresh, valid
  until logout or account deletion. Treat it like a password; use TLS at your
  reverse proxy.
- Logging in to CotfeaOS grants a real shell on the server host, running as the
  non-root user who started the server with `systemctl --user`. Read `apps/terminal/README.md`.

## Verification

This repository is authored on a machine that cannot spawn processes, so builds
are verified in CI on Linux. See `docs/product/delivery-plan.md` §6 for the full
11-step manual verification (setup, login, multi-window drag / focus / three
buttons / dock restore, terminal `whoami`, logout).
