import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Store } from '../db/store.js';
import { toPublicUser } from '../db/store.js';
import {
  consumePasswordTiming,
  generateToken,
  tokenFingerprint,
  verifyPassword,
} from '../db/crypto.js';
import { PATHS } from '../config.js';
import { requireAuth } from '../plugins/auth.js';
import { ApiError, ok, parseCredentials } from '../schemas/index.js';

export function registerAuthRoutes(app: FastifyInstance, store: Store): void {
  // Login trades credentials for a long-lived token. Uninitialized servers
  // are rejected with 409 NOT_INITIALIZED by the gate in plugins/auth.ts
  // (repeated here so a direct handler call is still safe).
  app.post(
    PATHS.authLogin,
    async (request: FastifyRequest) => {
      if (!store.isInitialized()) throw new ApiError('NOT_INITIALIZED');

      const body = parseCredentials(request.body);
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
      return ok({ user: toPublicUser(user), token });
    },
  );

  // Logout deletes the stored fingerprint: the old token is 401 afterwards.
  app.post(PATHS.authLogout, { preHandler: requireAuth }, async (request) => {
    if (request.authFingerprint) store.removeSession(request.authFingerprint);
    return ok({ loggedOut: true });
  });

  app.get(PATHS.authMe, { preHandler: requireAuth }, async (request) => {
    return ok({ user: toPublicUser(request.authUser!) });
  });
}
