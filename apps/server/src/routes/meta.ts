import type { FastifyInstance } from 'fastify';
import type { ServerConfig } from '../config.js';
import {
  API_BASE,
  API_VERSION,
  MIN_CLIENT_VERSION,
  PATHS,
  SERVER_VERSION,
} from '../config.js';
import { ok } from '../schemas/index.js';

/**
 * Public (also in the uninitialized window). Version + terminal capability
 * probe. `apiVersion` / `minClientVersion` let the client gate a mismatched
 * server before attempting setup/login.
 */
export function registerMetaRoutes(app: FastifyInstance, config: ServerConfig): void {
  app.get(PATHS.meta, async () =>
    ok({
      serverVersion: SERVER_VERSION,
      apiVersion: API_VERSION,
      minClientVersion: MIN_CLIENT_VERSION,
      apiBase: API_BASE,
      terminal: {
        wsPath: PATHS.terminalWs,
        // Token is carried ONLY in the first WS frame, never in the URL/query.
        auth: 'first-frame',
        shell: config.terminal.shell,
        pty: true,
        resize: true,
      },
    }),
  );
}
