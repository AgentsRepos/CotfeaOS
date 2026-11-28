import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Store, UserRecord } from '../db/store.js';
import { tokenFingerprint } from '../db/crypto.js';
import { PATHS, SETUP_PUBLIC_PATHS } from '../config.js';
import { ApiError, isApiPath, normalizePath } from '../schemas/index.js';

declare module 'fastify' {
  interface FastifyRequest {
    /** Resolved from the Bearer token's SHA-256 fingerprint; undefined if invalid. */
    authUser?: UserRecord;
    /** The fingerprint (never the plaintext token) of the current session. */
    authFingerprint?: string;
  }
}

/** Bearer only. Tokens never appear in URL / query / logs. */
export function extractBearer(header: string | undefined): string | undefined {
  if (typeof header !== 'string') return undefined;
  const match = /^Bearer\s+(\S+)$/i.exec(header.trim());
  return match ? match[1] : undefined;
}

export function registerAuth(app: FastifyInstance, store: Store): void {
  // 1) Resolve Authorization: Bearer <token> against stored fingerprints.
  //    No expiry / refresh: a fingerprint stays valid until logout or account
  //    deletion, including across server restarts.
  app.addHook('onRequest', async (request: FastifyRequest) => {
    const token = extractBearer(request.headers.authorization);
    if (!token) return;
    const fingerprint = tokenFingerprint(token);
    const user = store.resolveToken(fingerprint);
    if (user) {
      request.authUser = user;
      request.authFingerprint = fingerprint;
    }
  });

  // 2) Uninitialized gate (AC-3 / decision 23): the ONLY reachable endpoints
  //    are setup/status, setup/admin and meta. Every other /api/* path —
  //    including the terminal WS Upgrade — is rejected with no data leak.
  //    Login gets the explicit 409 NOT_INITIALIZED; the rest get 401.
  app.addHook('onRequest', async (request: FastifyRequest) => {
    if (request.method === 'OPTIONS') return; // preflight is CORS' job
    const path = normalizePath(request.url);
    if (!isApiPath(path)) return; // no front-end assets on this server
    if (store.isInitialized() || SETUP_PUBLIC_PATHS.has(path)) return;
    throw new ApiError(path === PATHS.authLogin ? 'NOT_INITIALIZED' : 'UNAUTHORIZED');
  });
}

/** preHandler for protected routes: missing/invalid token -> 401. */
export async function requireAuth(request: FastifyRequest): Promise<void> {
  if (!request.authUser) {
    throw new ApiError('UNAUTHORIZED');
  }
}
