import { createRequire } from 'node:module';
import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import type { Context } from 'hono';
import type { UpgradeWebSocket, WSContext, WSEvents } from 'hono/ws';
import type { Store } from '../db/store.js';
import type { ServerConfig } from '../config.js';
import { PATHS } from '../config.js';
import { tokenFingerprint } from '../db/crypto.js';
import type { ApiApp } from '../http.js';

// ---------------------------------------------------------------------------
// node-pty ABI resolution (decision 23)
// ---------------------------------------------------------------------------
// node-pty is NOT based on N-API: its native addon is bound to
// process.versions.modules, so the deb ships one addon per Node major x arch
// under /usr/lib/cotfea-server/pty/<abi>-linux-<arch>/pty.node. addons are
// prebuilt in CI; nothing is ever compiled on the target host.
const PTY_ADDON_ROOT = '/usr/lib/cotfea-server/pty';
const SUPPORTED_ABIS: ReadonlySet<string> = new Set(['108', '115', '127', '147']); // Node 18 / 20 / 22 / 26
const require = createRequire(import.meta.url);

/**
 * The deb / CI name addon directories with Debian arch names (amd64/arm64),
 * while Node's process.arch reports x64/arm64. Probe the Debian name first,
 * then the raw Node value. Keep in sync with the loader in pty-build-plugin.mjs.
 */
function ptyArchNames(): string[] {
  return process.arch === 'x64' ? ['amd64', 'x64'] : [process.arch];
}

/**
 * This Node's ABI is outside the prebuilt matrix, or the matching pty.node
 * is missing / cannot be loaded. Callers surface the message and do not
 * spawn a shell.
 */
export class PtyAbiError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'PtyAbiError';
  }
}

/** Resolve, verify and actually load the ABI-matched pty.node for this Node. */
export function resolvePtyAddon(): string {
  const abi = process.versions.modules;
  const arch = process.arch;
  if (!SUPPORTED_ABIS.has(abi)) {
    throw new PtyAbiError(
      `Unsupported Node ABI ${abi} (process.versions.modules). This build ships ` +
        `node-pty addons for ABI 108/115/127/147 (Node 18/20/22/26) only; addons are ` +
        `prebuilt in CI and are never compiled on the target host.`,
    );
  }

  const tried: string[] = [];
  for (const name of ptyArchNames()) {
    const addon = `${PTY_ADDON_ROOT}/${abi}-linux-${name}/pty.node`;
    tried.push(addon);
    if (!existsSync(addon)) continue;
    try {
      // Loading here validates that the binary really matches this Node ABI.
      require(addon);
    } catch (err) {
      throw new PtyAbiError(`Cannot load ${addon}: ${(err as Error).message}`);
    }
    return addon;
  }

  throw new PtyAbiError(
    `No node-pty native addon for Node ABI ${abi} on ${arch}. Tried: ${tried.join(', ')}. ` +
      `Install the matching cotfea-server package; addons are prebuilt in CI ` +
      `and are never compiled on this host.`,
  );
}

// ---------------------------------------------------------------------------
// Minimal WebSocket surface.
// Hono's WSContext covers send/close. ping/pong/terminate live on the Node
// `ws` socket exposed as `WSContext.raw` (the documented Node path).
// ---------------------------------------------------------------------------
const OPEN_STATE = 1; // ws.WebSocket.OPEN

interface WsSocket {
  readonly readyState: number;
  send(data: string): void;
  close(code?: number, reason?: string): void;
}

/** The Node `ws` methods the Web standard WSContext does not expose. */
interface RawNodeSocket {
  ping(): void;
  terminate(): void;
  on(event: 'pong', listener: () => void): void;
}

function rawNodeSocket(ws: WSContext): RawNodeSocket | undefined {
  const raw = ws.raw as Partial<RawNodeSocket> | undefined;
  if (!raw || typeof raw.ping !== 'function' || typeof raw.terminate !== 'function' || typeof raw.on !== 'function') {
    return undefined;
  }
  return raw as RawNodeSocket;
}

function parseFrame(raw: unknown): Record<string, unknown> | null {
  let text: string;
  if (typeof raw === 'string') {
    text = raw;
  } else if (raw instanceof ArrayBuffer) {
    text = Buffer.from(raw).toString('utf8');
  } else if (ArrayBuffer.isView(raw)) {
    text = Buffer.from(raw.buffer, raw.byteOffset, raw.byteLength).toString('utf8');
  } else if (Buffer.isBuffer(raw)) {
    text = raw.toString('utf8');
  } else if (Array.isArray(raw)) {
    text = Buffer.concat(raw as Buffer[]).toString('utf8');
  } else {
    return null;
  }
  try {
    const value = JSON.parse(text) as unknown;
    return value && typeof value === 'object' ? (value as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

function clampInt(value: unknown, min: number, max: number, fallback: number): number {
  return typeof value === 'number' && Number.isInteger(value) && value >= min && value <= max
    ? value
    : fallback;
}

// ---------------------------------------------------------------------------
// PTY session
// ---------------------------------------------------------------------------
type PtyModule = typeof import('node-pty');
let ptyModule: PtyModule | null = null;

/** Dynamic so HTTP-only requests never touch the native addon. */
async function ensurePty(): Promise<PtyModule> {
  if (!ptyModule) ptyModule = await import('node-pty');
  return ptyModule;
}

interface PtySession {
  write(data: string): void;
  resize(cols: number, rows: number): void;
  kill(): void;
}

function spawnPty(
  pty: PtyModule,
  config: ServerConfig,
  cols: number,
  rows: number,
  socket: WsSocket,
): PtySession {
  // Shell identity = the Linux user who started this process with
  // systemctl --user. No uid/gid override, no account mapping, no sudo
  // wrapper, no sandbox. The shell starts in that user's home.
  const home = process.env.HOME?.trim();
  let cwd = config.dataDir;
  if (home) cwd = home;
  else {
    try {
      cwd = homedir();
    } catch {
      cwd = config.dataDir;
    }
  }
  const term = pty.spawn(config.terminal.shell, [], {
    name: 'xterm-256color',
    cols,
    rows,
    cwd,
    env: { ...process.env } as Record<string, string>,
  });

  term.onData((data: string) => {
    if (socket.readyState === OPEN_STATE) {
      socket.send(JSON.stringify({ type: 'output', data }));
    }
  });
  term.onExit(() => {
    try {
      if (socket.readyState === OPEN_STATE) socket.close(1000, 'shell exited');
    } catch {
      // best effort
    }
  });

  return {
    write(data: string): void {
      term.write(data);
    },
    resize(c: number, r: number): void {
      term.resize(c, r);
    },
    kill(): void {
      const pid = term.pid;
      try {
        term.kill();
      } catch {
        // already gone
      }
      // Kill the WHOLE session process group so no orphan survives.
      if (pid > 0) {
        try {
          process.kill(-pid, 'SIGKILL');
        } catch {
          // already gone
        }
      }
    },
  };
}

// ---------------------------------------------------------------------------
// Connection lifecycle
// ---------------------------------------------------------------------------
// Liveness probe cadence. This is CONNECTION liveness detection (decision 22),
// not an idle timeout, not a grace period and not a fallback reaper thread.
const PING_INTERVAL_MS = 15_000;

function terminalEvents(c: Context, store: Store, config: ServerConfig): WSEvents {
  // Defense in depth for the WS Upgrade (CORS already rejects other origins
  // without touching response headers). No credentials are read from the URL.
  const rawOrigin = c.req.header('origin');
  const origin = typeof rawOrigin === 'string' && rawOrigin.length > 0 ? rawOrigin : undefined;

  let authenticated = false;
  let session: PtySession | null = null;
  let closed = false;
  let rejected = false;
  let alive = true;
  let heartbeat: ReturnType<typeof setInterval> | null = null;

  /** The single "close window" path: kill the PTY process group immediately. */
  const cleanup = (): void => {
    if (closed) return;
    closed = true;
    if (heartbeat) clearInterval(heartbeat);
    heartbeat = null;
    if (session) session.kill();
    session = null;
  };

  return {
    onOpen(_evt, ws) {
      if (!store.isOriginAllowed(origin) || !store.isInitialized()) {
        rejected = true;
        try {
          ws.close(1008, 'not allowed');
        } catch {
          // best effort
        }
        return;
      }

      // ping/pong tells us whether the link is still alive. A missed pong is
      // treated exactly like a window close: immediate process-group kill.
      // These methods exist on the Node `ws` socket, not on WSContext.
      const raw = rawNodeSocket(ws);
      if (!raw) {
        rejected = true;
        try {
          ws.close(1011, 'pty unavailable');
        } catch {
          // best effort
        }
        return;
      }
      raw.on('pong', () => {
        alive = true;
      });
      heartbeat = setInterval(() => {
        if (closed) return;
        if (!alive) {
          cleanup();
          try {
            raw.terminate();
          } catch {
            // best effort
          }
          return;
        }
        alive = false;
        try {
          raw.ping();
        } catch {
          cleanup();
        }
      }, PING_INTERVAL_MS);
      // The HTTP server keeps the process alive. An interval must not.
      heartbeat.unref();
    },

    onClose() {
      cleanup();
    },

    onError() {
      cleanup();
    },

    onMessage(evt, ws) {
      if (closed || rejected) return;

      if (!authenticated) {
        // FIRST-FRAME AUTHENTICATION (decision 20 / AC-19):
        //   { type:"auth", token, serverId?, cols?, rows? }
        // `serverId` is a client-side keying / architecture reservation for
        // multiple servers: this build connects to exactly one server, so it is
        // NOT used to route, and no remote address is hardcoded here. The only
        // credential is the token in this frame; auth compares its fingerprint.
        const frame = parseFrame(evt.data);
        const token = frame && typeof frame.token === 'string' ? frame.token : '';
        if (
          frame === null ||
          frame.type !== 'auth' ||
          token.length === 0 ||
          store.resolveToken(tokenFingerprint(token)) === undefined
        ) {
          // No PTY created, no shell output ever emitted, no error frame with
          // data: just close the socket.
          cleanup();
          ws.close(1008, 'authentication failed');
          return;
        }

        authenticated = true;
        const cols = clampInt(frame.cols, 1, 500, 80);
        const rows = clampInt(frame.rows, 1, 200, 24);
        // Architecture reservation: the client keys its connection/credential
        // store by serverId. This build connects to exactly one server, so the
        // value is only echoed back — never used to route, select a store or
        // hardcode a remote address.
        const serverId = typeof frame.serverId === 'string' ? frame.serverId : undefined;

        try {
          resolvePtyAddon();
        } catch (err) {
          // Explicit error for a Node version outside the compiled ABI matrix;
          // still no PTY and no shell output.
          ws.send(JSON.stringify({ type: 'error', message: (err as Error).message }));
          cleanup();
          ws.close(1011, 'pty unavailable');
          return;
        }

        void ensurePty()
          .then((pty) => {
            if (closed) return;
            session = spawnPty(pty, config, cols, rows, ws);
            if (ws.readyState === OPEN_STATE) {
              ws.send(JSON.stringify({ type: 'ready', serverId: serverId ?? null }));
            }
          })
          .catch((err: unknown) => {
            ws.send(JSON.stringify({ type: 'error', message: (err as Error).message }));
            cleanup();
            ws.close(1011, 'pty unavailable');
          });
        return;
      }

      // Authenticated frames: terminal input / resize. Frames arriving before
      // the asynchronous spawn completes are ignored (no PTY exists yet).
      const frame = parseFrame(evt.data);
      if (!frame || !session) return;
      if (frame.type === 'input' && typeof frame.data === 'string') {
        session.write(frame.data);
      } else if (frame.type === 'resize') {
        session.resize(clampInt(frame.cols, 1, 500, 80), clampInt(frame.rows, 1, 200, 24));
      }
    },
  };
}

/**
 * WS endpoint /api/terminal/v1/ws — NO credentials in URL/query, NO one-time
 * ticket, NO /api/terminal/v1/session endpoint (decision 20).
 *
 * `upgradeWebSocket` comes from `@hono/node-ws` (`ws` under the hood). The
 * Node server calls `injectWebSocket` when it starts listening; unit tests
 * that only use `app.request()` never open a socket.
 */
export function registerTerminalWs(
  app: ApiApp,
  upgradeWebSocket: UpgradeWebSocket,
  store: Store,
  config: ServerConfig,
): void {
  app.get(
    PATHS.terminalWs,
    upgradeWebSocket((c) => terminalEvents(c, store, config)),
  );
}
