import type { Hono } from 'hono';
import type { UserRecord } from './db/store.js';

/**
 * Per-request variables. The Bearer token itself is never stored here — only
 * the resolved user and the SHA-256 fingerprint of the presented token.
 */
export type AppEnv = {
  Variables: {
    authUser?: UserRecord;
    authFingerprint?: string;
  };
};

export type ApiApp = Hono<AppEnv>;
