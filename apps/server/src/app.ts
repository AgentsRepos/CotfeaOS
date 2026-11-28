import { serve, type ServerType } from '@hono/node-server';
import { createNodeWebSocket } from '@hono/node-ws';
import { Hono } from 'hono';
import type { ContentfulStatusCode } from 'hono/utils/http-status';
import type { AddressInfo } from 'node:net';
import type { ServerConfig } from './config.js';
import { Store } from './db/store.js';
import type { AppEnv } from './http.js';
import { registerCors } from './plugins/cors.js';
import { registerAuth } from './plugins/auth.js';
import { registerSetupRoutes } from './routes/setup.js';
import { registerAuthRoutes } from './routes/auth.js';
import { registerMetaRoutes } from './routes/meta.js';
import { registerAppsRoutes } from './routes/apps.js';
import { registerTerminalWs } from './terminal/ws.js';
import { ApiError, fail } from './schemas/index.js';

export interface ListenInfo {
  port: number;
}

/**
 * The built app. HTTP is exercised with the standard `request()` (no listen).
 * `listen()` binds the Node adapter and attaches the `ws` upgrade listener.
 */
export interface CotfeaApp {
  request: Hono<AppEnv>['request'];
  fetch: Hono<AppEnv>['fetch'];
  listen(host: string, port: number): Promise<ListenInfo>;
  close(): Promise<void>;
}

function errorStatus(err: unknown): { body: ReturnType<typeof fail>; status: ContentfulStatusCode } {
  if (err instanceof ApiError) {
    return { body: fail(err.code, err.message), status: err.status as ContentfulStatusCode };
  }
  // Body parsers surface a 400 for malformed JSON. Anything else is generic
  // and is not logged: the message may contain a request body or a token.
  if ((err as { status?: number }).status === 400) {
    return { body: fail('INVALID_BODY'), status: 400 };
  }
  return { body: fail('INTERNAL_ERROR'), status: 500 };
}

/** Build the API-only Hono app. No static front end is served. */
export async function buildApp(config: ServerConfig): Promise<CotfeaApp> {
  const app = new Hono<AppEnv>();
  const store = new Store(config.dataDir);
  // Created before routes so the upgrade middleware and the listener share
  // this app instance. The WebSocketServer uses `{ noServer: true }`; nothing
  // listens until `listen()` calls `injectWebSocket`.
  const { injectWebSocket, upgradeWebSocket, wss } = createNodeWebSocket({ app });

  app.onError((err, c) => {
    const rendered = errorStatus(err);
    return c.json(rendered.body, rendered.status);
  });

  app.notFound((c) => {
    // This server exposes /api/* only; it does not host client assets.
    return c.json(fail('NOT_FOUND'), 404);
  });

  // Hook order matters: CORS short-circuits OPTIONS, then the auth gate.
  // CORS deliberately does not mutate headers on a WebSocket upgrade.
  registerCors(app, store);
  registerAuth(app, store);

  registerSetupRoutes(app, store);
  registerAuthRoutes(app, store);
  registerMetaRoutes(app, config);
  registerAppsRoutes(app);

  registerTerminalWs(app, upgradeWebSocket, store, config);

  let server: ServerType | undefined;
  let closed: Promise<void> | undefined;

  return {
    request: (input, init, env) => app.request(input, init, env),
    fetch: (request, env, executionCtx) => app.fetch(request, env, executionCtx),
    listen(host, port) {
      return new Promise<ListenInfo>((resolve, reject) => {
        let settled = false;
        const httpServer = serve(
          {
            fetch: app.fetch,
            hostname: host,
            port,
          },
          (info: AddressInfo) => {
            if (settled) return;
            settled = true;
            const bound = info && typeof info === 'object' && 'port' in info ? info.port : port;
            resolve({ port: bound });
          },
        );
        server = httpServer;
        // Must run before any upgrade arrives. Header-mutating middleware is
        // skipped for Upgrade: websocket so this listener can still match the
        // connection symbol `@hono/node-ws` stashes on `c.env`.
        injectWebSocket(httpServer);
        httpServer.once('error', (err) => {
          if (settled) return;
          settled = true;
          reject(err);
        });
      });
    },
    close() {
      if (closed) return closed;
      closed = (async () => {
        await new Promise<void>((resolve) => {
          wss.close(() => resolve());
        });
        const httpServer = server;
        if (!httpServer) return;
        await new Promise<void>((resolve, reject) => {
          httpServer.close((err) => {
            if (err && (err as NodeJS.ErrnoException).code !== 'ERR_SERVER_NOT_RUNNING') {
              reject(err);
              return;
            }
            resolve();
          });
        });
      })();
      return closed;
    },
  };
}
