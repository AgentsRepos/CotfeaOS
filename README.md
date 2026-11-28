# CotfeaOS

English · [简体中文](README.zh-CN.md)

CotfeaOS is an open-source Web Desktop / NAS management framework for Linux, in
the spirit of fnOS. It is designed to be installed on a self-hosted home server
and administered entirely from a browser.

> **Status: baseline v3.1 — signed off (2026-11-27), with change 12 (window scope
> correction).** The requirement baseline is frozen. **Phase 3 implementation is
> on disk** (the three independent `apps/{server,client,terminal}` projects,
> packaging, scripts, CI, `install.sh` and `Taskfile.yml`), and **Phase 4 static
> consistency review has passed** (decisions 25–27 verified, cross-file contracts
> closed; a follow-up review also found and fixed a first-step CI blocker — missing
> `pnpm-lock.yaml`, decision 28). No build is published yet — this workstation
> cannot spawn external processes, so builds and tests are verified in CI, the only
> real validation path.
>
> **Change 8/9**: the seven pre-implementation decisions are recorded and the two
> open items are settled — Node is an external dependency (`Depends: nodejs (>= 18)`,
> not bundled, no Node 22 pin) with a plain-JSON account store; the out-of-the-box
> CORS mechanism is left to the architect. See `docs/product/`.
>
> **Change 12**: the "minimal window system" is replaced by a **full desktop window
> system** — dragging, z-order/focus, the three buttons and taskbar restore are all
> in scope for this release. See `docs/product/`.

## What this release delivers

- **Two independent `.deb` packages**, client/server separated:
  - `cotfea-server` — Node API on `127.0.0.1:8081`, no front-end hosting
  - `cotfea-client` — Vue3 Web Desktop on `:8080` with its own lightweight
    static service and unit
- **First-run setup**: a server with no user forces creation of an administrator
  (username + hashed password) at `/setup`; all other `/api/*` are rejected
  until initialization completes.
- **Login**: username + password, long-lived Bearer token (no expiry, no refresh;
  invalidated on logout), session persistence across service restarts, logout and
  unauthenticated interception.
- **Full desktop window system**: multiple windows open at once, each draggable
  by its title bar; click-to-focus with visible z-order / active state; maximize /
  minimize / close are real state transitions; minimized windows are restorable
  from the taskbar. Positions, z-index and focus are owned by the framework-level
  WindowManager, not by individual components.
- **Terminal component** (`apps/terminal`): a real shell — an xterm.js window on
  the client and a PTY/WebSocket endpoint on the server. Bash by default,
  configurable. Closing the window kills the PTY process group immediately.
  It is the first real component and the reference implementation of the
  component contract.
- **Per-server isolation**: every server has its own account store, session and
  initialization. Multi-server connection is an architecture reservation keyed
  by `serverId`; this release connects to one server with no server-list UI and
  no SSO.
- **Loopback by default**: the server binds `127.0.0.1` only. Exposing it beyond
  the host is the operator's responsibility via a reverse proxy.
- **Out of the box**: after installing and starting both services, the only manual
  step is entering the server address in the page — no config file edits, no CORS
  whitelist to maintain by hand.
- **Release**: amd64/arm64 `.deb` packages, tarballs and `SHA256SUMS`, modeled
  on [`AgentsRepos/mingle-cli`](https://github.com/AgentsRepos/mingle-cli).

## Tech stack

| Layer | Choice |
|---|---|
| Server | Node.js (external system dependency, `>= 18`) + Hono on Node (TypeScript). Previous selection: Fastify 4 |
| Client | Vue3 + TypeScript + Vite 8 (Rolldown + Oxc) + Pinia. Previous selection: Vite 6 |
| Storage | Plain-JSON account store (atomic `writeFile` + `rename`, `init.lock`) — no SQLite |
| Terminal | `node-pty` + WebSocket |
| Toolchain | pnpm 10 + corepack, esbuild, `dpkg-deb` |
| Service | two systemd units, `cotfea-service` helper on the server |
| License | MIT |

> **Node.js is an external dependency (change 9, option A).** It is declared via
> `Depends: nodejs (>= 18)` and is **not bundled into the `.deb` packages**; there
> is no Node 22 pin. Debian 12 ships Node 18.19.0 and satisfies this, while
> Ubuntu 22.04 ships Node 12.22.9 and needs NodeSource (or Ubuntu 24.04) first —
> this is a runtime prerequisite, not a configuration step. `node-pty` binaries
> are built per target Node major × architecture in CI. The earlier
> "Node 22 + built-in `node:sqlite`" idea is dropped: the account store is a
> plain JSON file with atomic writes. See `docs/product/decisions.md` §2.1.

## Repository layout

```
README.md · README.zh-CN.md      # project docs (English default + Chinese)
docs/product/                     # product docs — Chinese only
apps/
  server/                         # Node API, independent project
  client/                         # Web Desktop SPA, independent project
  terminal/                       # terminal component, independent project
packaging/{server,client}/        # deb control, maintainer scripts, systemd units
scripts/ · .github/workflows/     # build and release
```

This is a monorepo with independent sub-projects under `apps/`. Each component
has its own `package.json`, bilingual README and source tree, and can be built
on its own. The root workspace is only an orchestration layer.

## Documentation

- [Product documentation](docs/product/README.md) — requirement baseline,
  user stories, acceptance criteria, roadmap, decisions and changelog.
- **Language convention**: product docs are Chinese only; this root README is
  English by default with a Chinese counterpart; component READMEs are bilingual.

## Security note

Opening the terminal grants command execution on the host running the server.
The shell runs as the same Linux user that runs the `cotfea-server` service —
there is no account mapping, switching, sudo wrapping or sandboxing. **Both
services run as a dedicated non-root `cotfea` account** (confirmed decision).
The server listens on `127.0.0.1` by default, so a reverse proxy is the network
boundary, and the Bearer token is the real authentication boundary. The token is
long-lived with no expiry, so treat it as a long-term credential. See
`docs/product/decisions.md` for the full rationale.

## Linux verification (planned, not runnable yet)

The current workstation cannot spawn external processes, so no build or test has
been executed here. On a target Debian 12 / Ubuntu 22.04 host the plan is:

```sh
corepack enable && pnpm -v
# Skeleton phase: pnpm-lock.yaml is not committed yet (this workstation cannot run
# pnpm). The first install generates it; commit it afterwards so CI / build.mjs
# / Taskfile automatically switch back to reproducible --frozen-lockfile installs.
if [ -f pnpm-lock.yaml ]; then pnpm install --frozen-lockfile; else pnpm install --no-frozen-lockfile; fi
pnpm -r build
node scripts/build.mjs --arch amd64      # and arm64
sha256sum -c SHA256SUMS
dpkg -i cotfea-server.deb cotfea-client.deb
# first-run: enter the server address in the page — no manual config editing
systemctl enable --now cotfea-server cotfea-client
```

Then open `http://<host>:8080` and walk through setup → login → desktop →
terminal. Verification steps will be finalized with the delivery plan.

## License

MIT. LICENSE and NOTICE will be added with the implementation skeleton.
