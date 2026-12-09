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
> committed. The software version is 0.2.1.
>
> `.github/workflows/release.yml` builds four `.deb` packages, four tarballs,
> and `SHA256SUMS` when a `v*` tag is pushed or the workflow is run manually,
> then runs `gh release create`. The installer reads the latest stable release
> and does not create a tag or a release itself. If none has been published, it
> exits with an error and tells you to build locally. CI
> (`.github/workflows/ci.yml`) builds the packages and runs the install-script
> checks.
>
> **Change 8/9**: the seven pre-implementation decisions are recorded and the two
> open items are settled — Node is an external runtime dependency (not a package
> `Depends`, not bundled, not pinned to 22) with a plain-JSON account store; the
> out-of-the-box CORS mechanism is left to the architect. See `docs/product/`.
>
> **Changes 18 and 19**: the services are systemd user services. Whoever runs
> `systemctl --user` owns the process and the terminal shell, and that account
> is not root. Installing does not require Node.js.
>
> **Change 12**: the "minimal window system" is replaced by a **full desktop window
> system** — dragging, z-order/focus, the three buttons and taskbar restore are all
> in scope for this release. See `docs/product/`.

## Install

Linux amd64 and arm64. Installing does **not** require Node.js, and the packages do not depend on the
`nodejs` package, bundle Node, or pin Node 22. Node.js 18 or newer is required
only when the user who runs `systemctl --user` starts the service. That user's
own environment is searched (PATH, nvm, fnm, volta, asdf, nodenv, n, or mise). The
root PATH used by `sudo` is not. Logging in gives a real shell on the server
host as that same non-root user.

The installer does **not** enable or start systemd. Finish first-time setup on
this machine before any reverse proxy (decision 21). `cotfea-server` listens
on `127.0.0.1:8081` only. `cotfea-client` listens on `0.0.0.0:8080` by default;
use `http://127.0.0.1:8080` for first-time setup. The first successful
`POST /setup/admin` stores that request's Origin as the only allowed origin,
so the order is:

1. Start the service or services you installed, when you choose to.
2. Open `http://127.0.0.1:8080` and complete setup against `http://127.0.0.1:8081`.
3. Only then publish the server through a reverse proxy.

### From a GitHub Release

[`install.sh`](install.sh) reads the latest stable release of this repository,
downloads this machine's packages over HTTPS, and checks every file it
installs against that release's `SHA256SUMS`. With no package name it
installs both `cotfea-server` and `cotfea-client`. On Debian or Ubuntu it
installs the `.deb` packages. Without `dpkg`, it unpacks the tarballs onto
`/`. Those archives are the package directory trees (fixed paths under `/usr`,
including systemd user units), not a portable prefix, so there is no install
under `~/.local`. Config and data are created later for the user who starts
the service.

The script does not create a tag or a GitHub Release. If no stable release
has been published, the command fails and tells you to build locally.

```sh
curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh
curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- server
curl -fsSL https://raw.githubusercontent.com/AgentsRepos/CotfeaOS/main/install.sh | sudo sh -s -- client
```

`server` installs only `cotfea-server`. `client` installs only
`cotfea-client`. Naming both, or naming neither, installs both packages.
The other package is not downloaded and does not need to be in the release.
The same words work with `--online`, `--local`, `--download`, and `--arch`
(`--server` and `--client` are the same selectors).

Save the checksummed packages without installing them:

```sh
./install.sh --download
./install.sh --download server
```

`--download server` saves `SHA256SUMS` plus that architecture's server
`.deb` and `.tar.gz`. It does not download the client files.

### From packages you already have

This path does not contact GitHub. It is what a local build uses. The
directory must contain `SHA256SUMS`. Installing both packages also needs
the two `.deb` files for this architecture
(`cotfea-server_<version>_<arch>.deb` and
`cotfea-client_<version>_<arch>.deb`). Those two versions must match.
Installing one package needs only that package; the other file can be absent,
and the version check is skipped.

```sh
sudo ./install.sh --local ./dist
sudo ./install.sh ./dist amd64
sudo ./install.sh --local ./dist client
```

`server` and `client` are not directory names. A directory that is literally
named `server` or `client` is selected with `--local`:

```sh
sudo ./install.sh --local server
```

With no arguments, an existing `./dist` directory is installed the same way.
Pass `--online` to ignore it and use GitHub instead. On a machine without
`dpkg`, the same directory's matching `.tar.gz` files are used.

## What this release delivers

- **Two independent `.deb` packages**, client/server separated:
  - `cotfea-server` — Node API on `127.0.0.1:8081` only, no front-end hosting.
    It does not depend on the client package.
  - `cotfea-client` — Vue3 Web Desktop. The package listens on `0.0.0.0:8080`
    by default, with its own lightweight static service and unit. It does not
    depend on the server package.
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
| Service | two systemd **user** units; one `cotfea-service` CLI, one service name per command |
| License | MIT |

> **Node.js is an external runtime dependency (change 9, option A, narrowed by
> change 19).**
> It is **not** a `.deb` dependency and is **not bundled**; there is no Node 22
> pin. The account that runs `systemctl --user` must have Node.js >= 18.
> Ubuntu 22.04's distro package is 12.22.9, which is too old to *start* the
> service, but it does not block installation. `node-pty` binaries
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
The shell runs as the same Linux user that starts `cotfea-server` with
`systemctl --user` — there is no account mapping, switching, sudo wrapping or
sandboxing. **That user is not root.** The services refuse to run as root.
After logout they stop unless an administrator has run `loginctl enable-linger`
for that user. The installer does not do this. Config defaults to
`~/.config/cotfea/config.json` and data to `~/.local/state/cotfea`.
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

That install does not contact GitHub and does not enable the services. As the
normal user who should own them, run one service at a time:

```sh
cotfea-service enable --now server
cotfea-service enable --now client
```

To move one installed package to the latest published release, run that
command as the normal user, not under sudo:

```sh
cotfea-service update server
cotfea-service update client
```

Each command updates only that package. `install.sh` checks the release
`SHA256SUMS`. The same version is left in place and is not restarted. A
newer local package is not downgraded. Otherwise `update` asks `sudo` to
write `/usr` — a password prompt is expected — then reloads the user manager
and restarts only that service. It does not enable the unit and does not
enable linger. There is no install under `~/.local`.

Then open `http://127.0.0.1:8080`
and finish setup before adding a reverse proxy. Publishing is a separate step:
push a `v*` tag, or run the Release workflow. This repository does not publish
from a pull request.

## License

MIT. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

CotfeaOS is not affiliated with or endorsed by fnOS / 飞牛.
