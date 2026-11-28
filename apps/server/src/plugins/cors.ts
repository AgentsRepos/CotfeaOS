import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import type { Store } from '../db/store.js';
import { ApiError, isApiPath, normalizePath } from '../schemas/index.js';

/**
 * Origin whitelist (decision 21) + CORS preflight.
 *
 * - Uninitialized window: any Origin is allowed for OPTIONS and for the three
 *   setup/meta endpoints; other /api/* paths are still rejected by the
 *   uninitialized gate in plugins/auth.ts.
 * - After the first successful /setup/admin, origins.json is locked to that
 *   single Origin; every /api/* request and WS Upgrade carrying a different
 *   Origin gets 403 ORIGIN_NOT_ALLOWED.
 * - Preflight always advertises GET,POST,OPTIONS + Authorization,Content-Type,
 *   and every response carries `Vary: Origin`.
 */
export function registerCors(app: FastifyInstance, store: Store): void {
  app.addHook('onRequest', async (request: FastifyRequest, reply: FastifyReply) => {
    reply.header('Vary', 'Origin');
    const raw = request.headers.origin;
    const origin = typeof raw === 'string' ? raw : undefined;
    const path = normalizePath(request.url);

    if (request.method === 'OPTIONS') {
      if (!store.isOriginAllowed(origin)) {
        throw new ApiError('ORIGIN_NOT_ALLOWED');
      }
      if (origin) reply.header('Access-Control-Allow-Origin', origin);
      reply.header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
      reply.header('Access-Control-Allow-Headers', 'Authorization, Content-Type');
      // CORS preflight: 204 with no body (the only non-envelope response).
      reply.code(204).send();
      return;
    }

    if (!isApiPath(path)) return; // server hosts no front-end assets
    if (!store.isOriginAllowed(origin)) {
      throw new ApiError('ORIGIN_NOT_ALLOWED');
    }
    if (origin) reply.header('Access-Control-Allow-Origin', origin);
  });
}
