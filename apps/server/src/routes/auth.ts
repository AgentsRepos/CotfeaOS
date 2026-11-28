import type { Store } from '../db/store.js';
import { toPublicUser } from '../db/store.js';
import {
  consumePasswordTiming,
  generateToken,
  tokenFingerprint,
  verifyPassword,
} from '../db/crypto.js';
import { PATHS } from '../config.js';
import type { ApiApp } from '../http.js';
import { requireAuth } from '../plugins/auth.js';
import { ApiError, ok, parseCredentials, readJsonBody } from '../schemas/index.js';

export function registerAuthRoutes(app: ApiApp, store: Store): void {
  // Login trades credentials for a long-lived token. Uninitialized servers
  // are rejected with 409 NOT_INITIALIZED by the gate in plugins/auth.ts
  // (repeated here so a direct handler call is still safe).
  app.post(PATHS.authLogin, async (c) => {
    if (!store.isInitialized()) throw new ApiError('NOT_INITIALIZED');

    const body = parseCredentials(await readJsonBody(c.req));
    if (!body) throw new ApiError('INVALID_BODY');

    const user = store.findUserByUsername(body.username);
    if (!user) {
      // Spend one equivalent scrypt pass so an unknown username costs the
      // same as a wrong password (AC-6), then return the SAME 401 wording.
      consumePasswordTiming(body.password);
      throw new ApiError('BAD_CREDENTIALS');
    }
    if (!verifyPassword(body.password, user.passwordHash)) {
      throw new ApiError('BAD_CREDENTIALS');
    }

    const token = generateToken();
    store.addSession(tokenFingerprint(token), user.id);
    return c.json(ok({ user: toPublicUser(user), token }));
  });

  // Logout deletes the stored fingerprint: the old token is 401 afterwards.
  app.post(PATHS.authLogout, (c) => {
    requireAuth(c);
    const fingerprint = c.get('authFingerprint');
    if (fingerprint) store.removeSession(fingerprint);
    return c.json(ok({ loggedOut: true }));
  });

  app.get(PATHS.authMe, (c) => {
    requireAuth(c);
    return c.json(ok({ user: toPublicUser(c.get('authUser')!) }));
  });
}
