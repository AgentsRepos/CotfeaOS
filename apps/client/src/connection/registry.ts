/**
 * serverId-keyed connection and credential registry.
 *
 * Everything is keyed by `serverId` (the normalized server base URL). This
 * release connects to exactly one server and therefore keeps one "active"
 * serverId pointer, but there is NO hardcoded server address and NO global
 * singleton token: a token is always read back through getToken(serverId) at
 * request time. Adding a multi-server UI later only needs more entries here.
 *
 * Credentials live in localStorage so a page reload keeps the session (the
 * token is long-lived: no expiry, no refresh). Window state deliberately never
 * comes here -- the window registry is in-memory only.
 */

export interface Connection {
  /** Normalized server base URL; also used as the serverId. */
  serverId: string
  baseUrl: string
  username: string | null
  token: string | null
}

const CONNECTIONS_KEY = 'cotfea.connections.v1'
const ACTIVE_KEY = 'cotfea.activeServerId.v1'

/** Contract base for all core REST calls. */
export const API_BASE = '/api/_core/v1'

function safeGet(key: string): string | null {
  try {
    return window.localStorage.getItem(key)
  } catch {
    return null
  }
}

function safeSet(key: string, value: string): void {
  try {
    window.localStorage.setItem(key, value)
  } catch {
    /* Storage may be unavailable (private mode). Credentials then live for this
       page only; the server-side token itself remains valid. */
  }
}

function safeRemove(key: string): void {
  try {
    window.localStorage.removeItem(key)
  } catch {
    /* ignore */
  }
}

function readAll(): Record<string, Connection> {
  const raw = safeGet(CONNECTIONS_KEY)
  if (!raw) return {}
  try {
    const parsed: unknown = JSON.parse(raw)
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as Record<string, Connection>
    }
  } catch {
    /* corrupt storage -> start clean */
  }
  return {}
}

function writeAll(all: Record<string, Connection>): void {
  safeSet(CONNECTIONS_KEY, JSON.stringify(all))
}

/**
 * Normalize a user-entered server address into a stable serverId / base URL.
 * Only an origin is accepted: any path, query, fragment or embedded credential
 * is rejected so a credential can never be smuggled into a request URL here.
 */
export function normalizeBaseUrl(input: string): string {
  const trimmed = input.trim()
  if (!trimmed) throw new Error('EMPTY_SERVER_ADDRESS')

  const withScheme = /^[a-z][a-z0-9+.-]*:\/\//i.test(trimmed)
    ? trimmed
    : `http://${trimmed}`
  let url: URL
  try {
    url = new URL(withScheme)
  } catch {
    throw new Error('INVALID_SERVER_ADDRESS')
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') {
    throw new Error('UNSUPPORTED_SCHEME')
  }
  if (url.username || url.password) throw new Error('CREDENTIAL_IN_ADDRESS')
  if (url.search || url.hash) throw new Error('QUERY_NOT_ALLOWED')
  if (url.pathname !== '/' && url.pathname !== '') throw new Error('PATH_NOT_ALLOWED')
  if (!url.hostname) throw new Error('INVALID_SERVER_ADDRESS')

  // url.origin normalizes host case and drops default ports, keeps :8081 etc.
  return url.origin
}

/** Register (or update) a server address and return its serverId. */
export function saveConnection(baseUrlInput: string): string {
  const baseUrl = normalizeBaseUrl(baseUrlInput)
  const serverId = baseUrl
  const all = readAll()
  const existing = all[serverId]
  all[serverId] = existing
    ? existing
    : { serverId, baseUrl, username: null, token: null }
  writeAll(all)
  return serverId
}

export function setActiveServerId(serverId: string): void {
  safeSet(ACTIVE_KEY, serverId)
}

export function getActiveServerId(): string | null {
  return safeGet(ACTIVE_KEY)
}

export function getConnection(serverId: string): Connection | null {
  return readAll()[serverId] ?? null
}

export function getBaseUrl(serverId: string): string | null {
  return getConnection(serverId)?.baseUrl ?? null
}

export function getToken(serverId: string): string | null {
  return getConnection(serverId)?.token ?? null
}

export function hasCredentials(serverId: string | null): boolean {
  if (!serverId) return false
  return Boolean(getConnection(serverId)?.token)
}

export function setCredentials(serverId: string, token: string, username: string): void {
  const all = readAll()
  const conn = all[serverId]
  if (!conn) throw new Error('UNKNOWN_SERVER_ID')
  conn.token = token
  conn.username = username
  all[serverId] = conn
  writeAll(all)
}

/** Clear the credential for this serverId but keep its address for re-login. */
export function clearCredentials(serverId: string): void {
  const all = readAll()
  const conn = all[serverId]
  if (!conn) return
  conn.token = null
  conn.username = null
  all[serverId] = conn
  writeAll(all)
}

export function getActiveUsername(): string | null {
  const id = getActiveServerId()
  if (!id) return null
  return getConnection(id)?.username ?? null
}

/** Build a core REST URL. `path` must start with "/". */
export function buildApiUrl(serverId: string, path: string): string {
  const base = getBaseUrl(serverId)
  if (!base) throw new Error('UNKNOWN_SERVER_ID')
  return `${base}${API_BASE}${path}`
}

// WebSocket URLs are built by the terminal component itself from its manifest
// `backend` (see apps/terminal/src/xterm/ws.ts): a component owns its own
// backend endpoint, and the URL/query never carries a credential.
