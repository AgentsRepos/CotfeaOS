import type { Store } from '../db/store.js';
import type { ApiApp } from '../http.js';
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
 *   and every ordinary HTTP response carries `Vary: Origin`.
 *
 * WebSocket upgrades are the exception to header mutation. Hono's Node
 * upgrade helper finalizes the 101 response itself; middleware that calls
 * `c.header()` on that same response (Vary / Access-Control-Allow-Origin)
 * either throws "Headers are immutable" or makes the upgrade listener drop
 * the connection. Origin is still enforced here, by returning 403 before
 * `upgradeWebSocket` runs, and again inside the socket as defense in depth.
 * Browsers do not need CORS response headers on a WebSocket handshake.
 */
function isWebSocketUpgrade(upgrade: string | undefined): boolean {
  return typeof upgrade === 'string' && upgrade.toLowerCase() === 'websocket';
}

export function registerCors(app: ApiApp, store: Store): void {
  app.use('*', async (c, next) => {
    const raw = c.req.header('origin');
    const origin = typeof raw === 'string' && raw.length > 0 ? raw : undefined;
    const path = normalizePath(c.req.path);

    if (isWebSocketUpgrade(c.req.header('upgrade'))) {
      if (isApiPath(path) && !store.isOriginAllowed(origin)) {
        throw new ApiError('ORIGIN_NOT_ALLOWED');
      }
      await next();
      return;
    }

    c.header('Vary', 'Origin');

    if (c.req.method === 'OPTIONS') {
      if (!store.isOriginAllowed(origin)) {
        throw new ApiError('ORIGIN_NOT_ALLOWED');
      }
      if (origin) c.header('Access-Control-Allow-Origin', origin);
      c.header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
      c.header('Access-Control-Allow-Headers', 'Authorization, Content-Type');
      // CORS preflight: 204 with no body (the only non-envelope response).
      return c.body(null, 204);
    }

    if (!isApiPath(path)) {
      await next();
      return;
    }
    if (!store.isOriginAllowed(origin)) {
      throw new ApiError('ORIGIN_NOT_ALLOWED');
    }
    if (origin) c.header('Access-Control-Allow-Origin', origin);
    await next();
  });
}
