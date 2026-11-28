import { readFileSync } from 'node:fs';

// --- Service metadata -----------------------------------------------------
// Single source of truth for the version FIELDS returned by `/setup/status`
// and `/meta`. This release only returns them as an architecture reservation:
// NO compatibility gate / rejection is performed (decision 25). Software
// versions are unified as 0.1.0; "v3.1" is the requirements baseline number,
// NOT a software version. API_VERSION is the API contract version (a separate
// scheme) and stays 'v1'.
export const SERVER_VERSION = '0.1.0';
export const API_VERSION = 'v1';
export const MIN_CLIENT_VERSION = '0.1.0';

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
export const DEFAULT_CONFIG: ServerConfig = {
  host: '127.0.0.1',
  port: 8081,
  dataDir: '/var/lib/cotfea',
  terminal: { shell: 'bash' },
};

export const CONFIG_PATH_ENV = 'COTFEA_CONFIG';
export const DEFAULT_CONFIG_PATH = '/etc/cotfea/config.json';

/**
 * Load /etc/cotfea/config.json (a conffile), overridable via COTFEA_CONFIG.
 * A missing file falls back to defaults so a bare `node dist/server.mjs` can
 * run in a dev checkout; a present-but-unreadable/invalid file is a hard error.
 * No Node executable path is ever hardcoded (Node is an external dependency).
 */
export function loadConfig(): ServerConfig {
  const path = process.env[CONFIG_PATH_ENV]?.trim() || DEFAULT_CONFIG_PATH;
  let raw: unknown;
  try {
    raw = JSON.parse(readFileSync(path, 'utf8')) as unknown;
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
      return { ...DEFAULT_CONFIG, terminal: { ...DEFAULT_CONFIG.terminal } };
    }
    throw new Error(`Cannot read config ${path}: ${(err as Error).message}`);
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
  const dataDir =
    typeof obj.dataDir === 'string' && obj.dataDir.length > 0 ? obj.dataDir : DEFAULT_CONFIG.dataDir;
  const shell =
    typeof terminal.shell === 'string' && terminal.shell.length > 0
      ? terminal.shell
      : DEFAULT_CONFIG.terminal.shell;

  return { host, port, dataDir, terminal: { shell } };
}
