/**
 * Core API client.
 *
 * - base `/api/_core/v1`
 * - unified envelope `{ok:true,data}` / `{ok:false,error:{code,message}}`
 * - Bearer token attached from the serverId-keyed credential store, never in a
 *   URL / query / log line
 * - 401 (on an authenticated request) clears that serverId's credential and
 *   routes to login; 403 / 409 surface an explicit, typed message
 */
import {
  buildApiUrl,
  clearCredentials,
  getBaseUrl,
  getToken,
} from './registry'

export interface ApiErrorPayload {
  code: string
  message: string
}

export class ApiError extends Error {
  readonly code: string
  readonly status: number
  constructor(code: string, message: string, status = 0) {
    super(message)
    this.name = 'ApiError'
    this.code = code
    this.status = status
  }
}

interface ApiEnvelope<T> {
  ok: boolean
  data?: T
  error?: ApiErrorPayload
}

export interface SetupStatus {
  initialized: boolean
  serverVersion?: string
  apiVersion?: string
  minClientVersion?: string
}

export interface ApiUser {
  username?: string
  [key: string]: unknown
}

export interface AuthResult {
  user?: ApiUser
  token: string
}

export interface MeResult {
  user?: ApiUser
}

/** Dispatched on a lost session; App.vue closes every window and shows login. */
export const AUTH_LOST_EVENT = 'cotfea:auth-lost'

export interface FetchApiOptions extends RequestInit {
  /** Set false for public endpoints (setup/status, setup/admin, login). */
  auth?: boolean
}

function payloadMessage(payload: unknown, fallback: string): string {
  if (payload && typeof payload === 'object') {
    const err = (payload as ApiEnvelope<unknown>).error
    if (err && typeof err.message === 'string' && err.message) return err.message
  }
  return fallback
}

function payloadCode(payload: unknown, fallback: string): string {
  if (payload && typeof payload === 'object') {
    const err = (payload as ApiEnvelope<unknown>).error
    if (err && typeof err.code === 'string' && err.code) return err.code
  }
  return fallback
}

/**
 * Perform a core API call for one serverId. `path` is a hardcoded contract path
 * (e.g. `/auth/me`) provided by our own code -- no caller-supplied URL and no
 * credential is ever concatenated into it.
 */
export async function fetchApi<T>(
  serverId: string,
  path: string,
  options: FetchApiOptions = {},
): Promise<T> {
  const { auth = true, ...init } = options
  if (!getBaseUrl(serverId)) {
    throw new ApiError('NO_SERVER', '尚未配置 server 地址')
  }

  const url = buildApiUrl(serverId, path)
  const token = auth ? getToken(serverId) : null
  const headers = new Headers(init.headers)
  if (init.body !== undefined && !headers.has('Content-Type')) {
    headers.set('Content-Type', 'application/json')
  }
  if (token) headers.set('Authorization', `Bearer ${token}`)

  let response: Response
  try {
    response = await fetch(url, { ...init, headers, credentials: 'omit' })
  } catch {
    throw new ApiError('NETWORK_ERROR', '无法连接 server，请检查地址与服务是否已启动')
  }

  let payload: unknown = null
  try {
    payload = await response.json()
  } catch {
    payload = null
  }

  // Only an authenticated request can "lose" a session. Public endpoints
  // (setup/admin, login) return 401 as an ordinary error (bad credentials,
  // not yet initialized) and must not wipe credentials or force navigation.
  if (response.status === 401 && token) {
    clearCredentials(serverId)
    window.dispatchEvent(
      new CustomEvent(AUTH_LOST_EVENT, { detail: { serverId } }),
    )
    throw new ApiError(
      payloadCode(payload, 'UNAUTHORIZED'),
      '登录状态已失效，请重新登录',
      response.status,
    )
  }

  if (response.status === 403) {
    throw new ApiError(
      payloadCode(payload, 'FORBIDDEN'),
      '来源校验未通过或越权：请先在本机完成首次初始化，再配置反向代理对外访问',
      response.status,
    )
  }

  if (response.status === 409) {
    throw new ApiError(
      payloadCode(payload, 'CONFLICT'),
      payloadMessage(payload, '状态冲突，操作被拒绝'),
      response.status,
    )
  }

  if (!response.ok) {
    throw new ApiError(
      payloadCode(payload, `HTTP_${response.status}`),
      payloadMessage(payload, `请求失败（HTTP ${response.status}）`),
      response.status,
    )
  }

  const envelope = payload as ApiEnvelope<T> | null
  if (!envelope || envelope.ok !== true) {
    throw new ApiError(
      payloadCode(payload, 'BAD_RESPONSE'),
      payloadMessage(payload, 'server 返回了无法识别的响应'),
      response.status,
    )
  }
  return envelope.data as T
}

/* ---- typed contract wrappers (paths are fixed contract constants) ---- */

export function getSetupStatus(serverId: string): Promise<SetupStatus> {
  // Public probe: no token attached, so a stale credential never affects it.
  return fetchApi<SetupStatus>(serverId, '/setup/status', { auth: false })
}

export function createAdmin(
  serverId: string,
  username: string,
  password: string,
): Promise<AuthResult> {
  return fetchApi<AuthResult>(serverId, '/setup/admin', {
    method: 'POST',
    body: JSON.stringify({ username, password }),
    auth: false,
  })
}

export function login(
  serverId: string,
  username: string,
  password: string,
): Promise<AuthResult> {
  return fetchApi<AuthResult>(serverId, '/auth/login', {
    method: 'POST',
    body: JSON.stringify({ username, password }),
    auth: false,
  })
}

export function logout(serverId: string): Promise<unknown> {
  return fetchApi<unknown>(serverId, '/auth/logout', { method: 'POST' })
}

export function getMe(serverId: string): Promise<MeResult> {
  return fetchApi<MeResult>(serverId, '/auth/me')
}

/** Human-readable message for any thrown value (used by the login/setup views). */
export function describeError(err: unknown): string {
  if (err instanceof ApiError) {
    switch (err.code) {
      case 'BAD_CREDENTIALS':
        return '用户名或密码错误'
      case 'NOT_INITIALIZED':
        return '该 server 尚未初始化，请先创建管理员'
      case 'ALREADY_INITIALIZED':
        return '该 server 已完成初始化，请直接登录'
      case 'WEAK_PASSWORD':
        // The server enforces a minimum of 8 characters (422 WEAK_PASSWORD).
        // Localize it instead of echoing the server's English message.
        return '密码强度不足：server 要求至少 8 个字符，请设置更长的密码'
      case 'FORBIDDEN':
        return err.message
      default:
        return err.message
    }
  }
  if (err instanceof Error) return err.message
  return '发生未知错误'
}
