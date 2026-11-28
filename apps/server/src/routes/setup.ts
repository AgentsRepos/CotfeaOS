import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Store, UserRecord } from '../db/store.js';
import { toPublicUser } from '../db/store.js';
import { generateToken, hashPassword, tokenFingerprint } from '../db/crypto.js';
import { InitLockBusyError, withInitLock } from '../db/init-lock.js';
import { API_VERSION, MIN_CLIENT_VERSION, PATHS, SERVER_VERSION } from '../config.js';
import {
  ApiError,
  isStrongPassword,
  ok,
  parseCredentials,
} from '../schemas/index.js';

export function registerSetupRoutes(app: FastifyInstance, store: Store): void {
  // Public. Also the only uninitialized-window endpoint that reports versions.
  app.get(PATHS.setupStatus, async () =>
    ok({
      initialized: store.isInitialized(),
      serverVersion: SERVER_VERSION,
      apiVersion: API_VERSION,
      minClientVersion: MIN_CLIENT_VERSION,
    }),
  );

  // Public in the uninitialized window. Creates the one administrator,
  // registers the request Origin, and issues the first long-lived token.
  app.post(
    PATHS.setupAdmin,
    async (request: FastifyRequest) => {
      const body = parseCredentials(request.body);
      if (!body) throw new ApiError('INVALID_BODY');
      if (!isStrongPassword(body.password)) throw new ApiError('WEAK_PASSWORD');

      const passwordHash = hashPassword(body.password);
      let user: UserRecord;
      try {
        user = withInitLock(store.dataDir, () => {
          // Write-before second check, still holding the O_EXCL lock.
          if (store.isInitialized()) throw new ApiError('ALREADY_INITIALIZED');
          return store.createAdmin(body.username, passwordHash);
        });
      } catch (err) {
        // A concurrent second setup request finds init.lock held.
        if (err instanceof InitLockBusyError) throw new ApiError('ALREADY_INITIALIZED');
        throw err;
      }

      // Decision 21: register THIS request's Origin once and lock it as the
      // single whitelist entry. No auto-append on later requests.
      const rawOrigin = request.headers.origin;
      store.registerOrigin(typeof rawOrigin === 'string' ? rawOrigin : undefined);

      const token = generateToken();
      store.addSession(tokenFingerprint(token), user.id);
      return ok({ user: toPublicUser(user), token });
    },
  );
}
