import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

// --- Service metadata -----------------------------------------------------
// Single source of truth for the version FIELDS returned by `/setup/status`
// and `/meta`. This release only returns them as an architecture reservation:
// NO compatibility gate / rejection is performed (decision 25). Software
// versions are unified as 0.2.0; "v3.1" is the requirements baseline number,
// NOT a software version. API_VERSION is the API contract version (a separate
// scheme) and stays 'v1'. 0.2.0 is a breaking bump from 0.1.0: systemd user
// services, an installer that does not need Node, and per-user config, data,
// and runtime identity.
export const SERVER_VERSION = '0.2.0';
export const API_VERSION = 'v1';
export const MIN_CLIENT_VERSION = '0.2.0';

export const API_BASE = '/api/_core/v1';
export const TERMINAL_WS_PATH = '/api/terminal/v1/ws';

/** All API paths. Routes, the auth gate and CORS refer to these constants. */
export const PATHS = {
  setupStatus: `${API_BASE}/setup/status`,
  setupAdmin: `${API_BASE}/setup/admin`,
  authLogin: `${API_BASE}/auth/login`,
  authLogout: `${API_BASE}/auth/logout`,
  authMe: `${API_BASE}/auth/me`,
  apps: `${API_BASE}/apps`,
  meta: `${API_BASE}/meta`,
  terminalWs: TERMINAL_WS_PATH,
} as const;

/**
 * Uninitialized-window public whitelist (decision 23 / AC-3): read-only and
 * setup-related endpoints only, no business data. Every other /api/* path
 * (including the terminal WS upgrade) is rejected while uninitialized.
 */
export const SETUP_PUBLIC_PATHS: ReadonlySet<string> = new Set<string>([
  PATHS.setupStatus,
  PATHS.setupAdmin,
  PATHS.meta,
]);

// --- Runtime configuration ------------------------------------------------
export interface TerminalConfig {
  /** Fixed shell. Configurable via config.json; the UI exposes no selector. */
  shell: string;
}

export interface ServerConfig {
  host: string;
  port: number;
  dataDir: string;
  terminal: TerminalConfig;
}

/** Loopback only by default. Never 0.0.0.0. The server hosts no front end. */
export const DEFAULT_CONFIG = {
  host: '127.0.0.1',
  port: 8081,
  terminal: { shell: 'bash' },
} as const;

export const CONFIG_PATH_ENV = 'COTFEA_CONFIG';
export const DATA_DIR_ENV = 'COTFEA_DATA_DIR';

/**
 * Exit status used when the process is root. systemd user units set
 * RestartPreventExitStatus=78 so a root refusal does not restart-loop.
 * sysexits EX_CONFIG.
 */
export const ROOT_REFUSAL_EXIT = 78;

/** True when this process is uid 0. Non-POSIX platforms have no getuid. */
export function runningAsRoot(): boolean {
  return typeof process.getuid === 'function' && process.getuid() === 0;
}

function nonEmpty(value: string | undefined): string | undefined {
  const trimmed = value?.trim();
  return trimmed ? trimmed : undefined;
}

/** First path of a systemd colon-separated directory list. */
function firstDirectory(value: string | undefined): string | undefined {
  const first = nonEmpty(value)?.split(':')[0];
  return nonEmpty(first);
}

function homeDir(): string {
  const fromEnv = nonEmpty(process.env.HOME);
  if (fromEnv) return fromEnv;
  return homedir();
}

/**
 * Per-user config directory of whoever started this process.
 * `$XDG_CONFIG_HOME/cotfea`, or `~/.config/cotfea` when that variable is unset.
 */
export function userConfigDir(): string {
  const xdg = nonEmpty(process.env.XDG_CONFIG_HOME);
  if (xdg) return join(xdg, 'cotfea');
  return join(homeDir(), '.config', 'cotfea');
}

/**
 * Per-user state directory of whoever started this process.
 * `$XDG_STATE_HOME/cotfea`, or `~/.local/state/cotfea` when that variable is unset.
 * Account store, sessions and origins live here. Not a shared system directory.
 */
export function userStateDir(): string {
  const xdg = nonEmpty(process.env.XDG_STATE_HOME);
  if (xdg) return join(xdg, 'cotfea');
  return join(homeDir(), '.local', 'state', 'cotfea');
}

/**
 * Config file path.
 * 1. COTFEA_CONFIG when set (missing file falls back; it is not created)
 * 2. $CONFIGURATION_DIRECTORY/config.json (systemd user ConfigurationDirectory=)
 * 3. the XDG config path above, created on first start when missing
 */
export function resolveConfigLocation(): { path: string; createIfMissing: boolean } {
  const explicit = nonEmpty(process.env[CONFIG_PATH_ENV]);
  if (explicit) return { path: explicit, createIfMissing: false };
  const fromSystemd = firstDirectory(process.env.CONFIGURATION_DIRECTORY);
  if (fromSystemd) return { path: join(fromSystemd, 'config.json'), createIfMissing: true };
  return { path: join(userConfigDir(), 'config.json'), createIfMissing: true };
}

/**
 * Data directory.
 * 1. dataDir in the config file, when set
 * 2. COTFEA_DATA_DIR
 * 3. $STATE_DIRECTORY (systemd user StateDirectory=; first entry)
 * 4. the XDG state path above
 */
export function resolveDataDir(fromFile?: string): string {
  if (fromFile && fromFile.length > 0) return fromFile;
  const explicit = nonEmpty(process.env[DATA_DIR_ENV]);
  if (explicit) return explicit;
  const fromSystemd = firstDirectory(process.env.STATE_DIRECTORY);
  if (fromSystemd) return fromSystemd;
  return userStateDir();
}

const DEFAULT_FILE_BODY = `${JSON.stringify(
  {
    host: DEFAULT_CONFIG.host,
    port: DEFAULT_CONFIG.port,
    terminal: { shell: DEFAULT_CONFIG.terminal.shell },
  },
  null,
  2,
)}\n`;

function writeDefaultConfig(path: string): void {
  mkdirSync(dirname(path), { recursive: true });
  try {
    writeFileSync(path, DEFAULT_FILE_BODY, { flag: 'wx', mode: 0o644 });
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== 'EEXIST') throw err;
  }
}

/**
 * Load the per-user config. A missing default file is created so the operator
 * has something to edit (terminal.shell) without a manual setup step.
 * A present-but-unreadable or invalid file is a hard error.
 * No Node executable path is ever hardcoded (Node is an external dependency).
 * dataDir is omitted from the written file so it keeps following this user.
 */
export function loadConfig(): ServerConfig {
  const location = resolveConfigLocation();
  let raw: unknown;
  try {
    raw = JSON.parse(readFileSync(location.path, 'utf8')) as unknown;
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
      if (!location.createIfMissing) {
        return {
          host: DEFAULT_CONFIG.host,
          port: DEFAULT_CONFIG.port,
          dataDir: resolveDataDir(undefined),
          terminal: { shell: DEFAULT_CONFIG.terminal.shell },
        };
      }
      writeDefaultConfig(location.path);
      raw = JSON.parse(readFileSync(location.path, 'utf8')) as unknown;
    } else {
      throw new Error(`Cannot read config ${location.path}: ${(err as Error).message}`);
    }
  }

  const obj = raw && typeof raw === 'object' ? (raw as Record<string, unknown>) : {};
  const terminal =
    obj.terminal && typeof obj.terminal === 'object'
      ? (obj.terminal as Record<string, unknown>)
      : {};

  const host = typeof obj.host === 'string' && obj.host.length > 0 ? obj.host : DEFAULT_CONFIG.host;
  const port =
    typeof obj.port === 'number' && Number.isInteger(obj.port) && obj.port > 0 && obj.port < 65536
      ? obj.port
      : DEFAULT_CONFIG.port;
  const fileDataDir = typeof obj.dataDir === 'string' && obj.dataDir.length > 0 ? obj.dataDir : undefined;
  const shell =
    typeof terminal.shell === 'string' && terminal.shell.length > 0
      ? terminal.shell
      : DEFAULT_CONFIG.terminal.shell;

  return { host, port, dataDir: resolveDataDir(fileDataDir), terminal: { shell } };
}
