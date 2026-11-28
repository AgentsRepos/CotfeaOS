import type { Context } from 'hono';
import type { Store } from '../db/store.js';
import { tokenFingerprint } from '../db/crypto.js';
import { PATHS, SETUP_PUBLIC_PATHS } from '../config.js';
import type { ApiApp, AppEnv } from '../http.js';
import { ApiError, isApiPath, normalizePath } from '../schemas/index.js';

/** Bearer only. Tokens never appear in URL / query / logs. */
export function extractBearer(header: string | undefined): string | undefined {
  if (typeof header !== 'string') return undefined;
  const match = /^Bearer\s+(\S+)$/i.exec(header.trim());
  return match ? match[1] : undefined;
}

export function registerAuth(app: ApiApp, store: Store): void {
  // 1) Resolve Authorization: Bearer <token> against stored fingerprints.
  //    No expiry / refresh: a fingerprint stays valid until logout or account
  //    deletion, including across server restarts.
  app.use('*', async (c, next) => {
    const token = extractBearer(c.req.header('authorization'));
    if (token) {
      const fingerprint = tokenFingerprint(token);
      const user = store.resolveToken(fingerprint);
      if (user) {
        c.set('authUser', user);
        c.set('authFingerprint', fingerprint);
      }
    }
    await next();
  });

  // 2) Uninitialized gate (AC-3 / decision 23): the ONLY reachable endpoints
  //    are setup/status, setup/admin and meta. Every other /api/* path —
  //    including the terminal WS Upgrade — is rejected with no data leak.
  //    Login gets the explicit 409 NOT_INITIALIZED; the rest get 401.
  app.use('*', async (c, next) => {
    if (c.req.method === 'OPTIONS') {
      await next();
      return;
    }
    const path = normalizePath(c.req.path);
    if (!isApiPath(path)) {
      await next();
      return;
    }
    if (store.isInitialized() || SETUP_PUBLIC_PATHS.has(path)) {
      await next();
      return;
    }
    throw new ApiError(path === PATHS.authLogin ? 'NOT_INITIALIZED' : 'UNAUTHORIZED');
  });
}

/** Missing/invalid token -> 401. Called at the start of protected handlers. */
export function requireAuth(c: Context<AppEnv>): void {
  if (!c.get('authUser')) {
    throw new ApiError('UNAUTHORIZED');
  }
}
