// HTTP contract layer: unified envelopes, error codes, request-body
// validation and small URL helpers. Kept free of the HTTP framework so
// routes, plugins and app.ts can all import it without cycles.

// --- Unified response envelope -------------------------------------------
// Every /api/* response is either {ok:true,data} or
// {ok:false,error:{code,message}}. OPTIONS preflight is the only exception
// (CORS protocol, 204 with no body).
export interface OkEnvelope<T> {
  ok: true;
  data: T;
}

export interface ErrEnvelope {
  ok: false;
  error: { code: ApiCode; message: string };
}

export type ApiCode =
  | 'UNAUTHORIZED'
  | 'BAD_CREDENTIALS'
  | 'FORBIDDEN'
  | 'ORIGIN_NOT_ALLOWED'
  | 'ALREADY_INITIALIZED'
  | 'NOT_INITIALIZED'
  | 'INVALID_BODY'
  | 'WEAK_PASSWORD'
  | 'INTERNAL_ERROR'
  | 'NOT_FOUND';

/** Status semantics: 401 missing/invalid token, 403 origin/authorization,
 *  409 state conflict, 400/422 invalid arguments. */
export const ERROR_STATUS: Record<ApiCode, number> = {
  UNAUTHORIZED: 401,
  BAD_CREDENTIALS: 401,
  FORBIDDEN: 403,
  ORIGIN_NOT_ALLOWED: 403,
  ALREADY_INITIALIZED: 409,
  NOT_INITIALIZED: 409,
  INVALID_BODY: 400,
  WEAK_PASSWORD: 422,
  INTERNAL_ERROR: 500,
  NOT_FOUND: 404,
};

export const ERROR_MESSAGE: Record<ApiCode, string> = {
  UNAUTHORIZED: 'Authentication required or token is invalid.',
  // One shared wording for wrong password AND unknown username (AC-6).
  BAD_CREDENTIALS: 'Invalid username or password.',
  FORBIDDEN: 'Forbidden.',
  ORIGIN_NOT_ALLOWED: 'Request origin is not allowed.',
  ALREADY_INITIALIZED: 'Server is already initialized.',
  NOT_INITIALIZED: 'Server is not initialized.',
  INVALID_BODY: 'Invalid request body.',
  WEAK_PASSWORD: 'Password does not meet the minimum strength requirement.',
  INTERNAL_ERROR: 'Internal server error.',
  NOT_FOUND: 'Not found.',
};

export function ok<T>(data: T): OkEnvelope<T> {
  return { ok: true, data };
}

export function fail(code: ApiCode, message?: string): ErrEnvelope {
  return { ok: false, error: { code, message: message ?? ERROR_MESSAGE[code] } };
}

export class ApiError extends Error {
  readonly code: ApiCode;
  readonly status: number;

  constructor(code: ApiCode, message?: string) {
    super(message ?? ERROR_MESSAGE[code]);
    this.name = 'ApiError';
    this.code = code;
    this.status = ERROR_STATUS[code];
  }
}

// Route handlers return c.json(ok(data)). Errors are thrown as ApiError and
// rendered centrally by app.ts. A body that is not JSON is the same 400 as a
// body that parses but is not a usable credentials object.
export async function readJsonBody(req: { json(): Promise<unknown> }): Promise<unknown> {
  try {
    return await req.json();
  } catch (err) {
    if (err instanceof ApiError) throw err;
    throw new ApiError('INVALID_BODY');
  }
}

// --- Request body validation ---------------------------------------------
export interface Credentials {
  username: string;
  password: string;
}

export const MIN_PASSWORD_LENGTH = 8;
export const MAX_USERNAME_LENGTH = 64;

/** Returns null for anything that is not a usable {username,password} body. */
export function parseCredentials(body: unknown): Credentials | null {
  if (!body || typeof body !== 'object') return null;
  const b = body as Record<string, unknown>;
  if (typeof b.username !== 'string' || typeof b.password !== 'string') return null;
  const username = b.username.trim();
  if (username.length === 0 || username.length > MAX_USERNAME_LENGTH) return null;
  if (b.password.length === 0) return null;
  return { username, password: b.password };
}

/** Minimal gate for 422 WEAK_PASSWORD. No extra policy is introduced. */
export function isStrongPassword(password: string): boolean {
  return password.length >= MIN_PASSWORD_LENGTH;
}

// --- URL helpers ----------------------------------------------------------
/** Strip query (credentials must never travel in the URL) and trailing slash. */
export function normalizePath(url: string): string {
  const q = url.indexOf('?');
  const path = q === -1 ? url : url.slice(0, q);
  return path.length > 1 ? path.replace(/\/+$/, '') : path;
}

export function isApiPath(path: string): boolean {
  return path === '/api' || path.startsWith('/api/');
}
