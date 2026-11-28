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
> `pnpm-lock.yaml`, decision 28). `pnpm-lock.yaml`, `LICENSE`, and `NOTICE` are
> committed. The software version is 0.1.0.
>
> **No GitHub Release is published yet** (there is no `v*` tag).
> `.github/workflows/release.yml` builds four `.deb` packages, four tarballs,
> and `SHA256SUMS` when a `v*` tag is pushed or the workflow is run manually,
> then runs `gh release create`. Until that release exists, the online installer
> exits with an error and tells you to build locally. It does not create a tag
> or a release. CI (`.github/workflows/ci.yml`) builds the packages and runs
> the install-script checks.
>
> **Change 8/9**: the seven pre-implementation decisions are recorded and the two
> open items are settled — Node is an external dependency (`Depends: nodejs (>= 18)`,
> not bundled, no Node 22 pin) with a plain-JSON account store; the out-of-the-box
> CORS mechanism is left to the architect. See `docs/product/`.
>
> **Change 12**: the "minimal window system" is replaced by a **full desktop window
> system** — dragging, z-order/focus, the three buttons and taskbar restore are all
> in scope for this release. See `docs/product/`.

## Install

Linux amd64 and arm64. **Node.js 18 or newer must already be installed.**
The packages depend on `nodejs (>= 18)` and do not bundle Node or pin Node 22.
Debian 12's `nodejs` package (18.19.0) is enough. Ubuntu 22.04's package is
12.22.9 and is not: install Node.js >= 18 from NodeSource, or use Ubuntu 24.04.
Logging in gives a real shell on the server host as the non-root user `cotfea`.

The installer does **not** enable or start systemd. Finish first-time setup on
this machine before any reverse proxy (decision 21). `cotfea-server` listens
on `127.0.0.1:8081` only. The first successful `POST /setup/admin` stores that
request's Origin as the only allowed origin, so the order is:

1. Start the two services when you choose to.
2. Open `http://127.0.0.1:8080` and complete setup against `http://127.0.0.1:8081`.
3. Only then publish the server through a reverse proxy.

### From a GitHub Release

[`install.sh`](install.sh) reads the latest stable release of this repository,
downloads this machine's `cotfea-server` and `cotfea-client` packages over
HTTPS, and checks them against that release's `SHA256SUMS`. On Debian or
Ubuntu it installs the two `.deb` packages. Without `dpkg`, it unpacks the
two tarballs onto `/`. Those archives are the package directory trees (fixed
paths, the `cotfea` user, and systemd), not a portable prefix, so there is
no install under `~/.local`.

**No release is published yet.** Until one exists, the command fails and
prints how to build locally. It does not create a tag or a GitHub Release.

```sh
curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh
```

Save the checksummed packages without installing them:

```sh
./install.sh --download
```

### From packages you already have

This path does not contact GitHub. It is what a local build uses. The
directory must contain `SHA256SUMS` plus the two `.deb` packages for this
architecture (`cotfea-server_<version>_<arch>.deb` and
`cotfea-client_<version>_<arch>.deb`).

```sh
sudo ./install.sh --local ./dist
sudo ./install.sh ./dist amd64
```

With no arguments, an existing `./dist` directory is installed the same way.
Pass `--online` to ignore it and use GitHub instead. On a machine without
`dpkg`, the same directory's matching `.tar.gz` pair is used.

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

## Build packages locally

`pnpm-lock.yaml` is committed. From a checkout, on Linux:

```sh
corepack enable && pnpm -v
pnpm install --frozen-lockfile
pnpm -r build
node scripts/build.mjs --arch amd64      # and, on that machine, arm64
(cd dist && sha256sum -c SHA256SUMS)
sudo ./install.sh --local ./dist
```

That install does not contact GitHub and does not enable the services. Start
them yourself after the package is on disk, then open `http://127.0.0.1:8080`
and finish setup before adding a reverse proxy. Publishing is a separate step:
push a `v*` tag, or run the Release workflow. This repository does not publish
from a pull request.

## License

MIT. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

CotfeaOS is not affiliated with or endorsed by fnOS / 飞牛.
