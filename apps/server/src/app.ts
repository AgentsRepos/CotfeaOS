import Fastify, { type FastifyInstance } from 'fastify';
import type { ServerConfig } from './config.js';
import { Store } from './db/store.js';
import { registerCors } from './plugins/cors.js';
import { registerAuth } from './plugins/auth.js';
import { registerSetupRoutes } from './routes/setup.js';
import { registerAuthRoutes } from './routes/auth.js';
import { registerMetaRoutes } from './routes/meta.js';
import { registerAppsRoutes } from './routes/apps.js';
import { registerTerminalWs } from './terminal/ws.js';
import { ApiError, fail, sendFail } from './schemas/index.js';

/** Build the API-only Fastify instance. No static front end is served. */
export async function buildApp(config: ServerConfig): Promise<FastifyInstance> {
  // Logger disabled: request headers (Authorization) and tokens are never logged.
  const app = Fastify({ logger: false });
  const store = new Store(config.dataDir);

  // Every error is rendered through the unified {ok:false,error:{code,message}}
  // envelope with the matching status code.
  app.setErrorHandler((err, _request, reply) => {
    if (err instanceof ApiError) {
      sendFail(reply, err.code, err.message);
      return;
    }
    // Fastify body parse / validation errors already carry statusCode 400.
    if ((err as { statusCode?: number }).statusCode === 400) {
      sendFail(reply, 'INVALID_BODY');
      return;
    }
    sendFail(reply, 'INTERNAL_ERROR');
  });

  app.setNotFoundHandler((_request, reply) => {
    // This server exposes /api/* only; it does not host client assets.
    reply.code(404).send(fail('NOT_FOUND'));
  });

  // Hook order matters: CORS short-circuits OPTIONS, then the auth gate.
  registerCors(app, store);
  registerAuth(app, store);

  registerSetupRoutes(app, store);
  registerAuthRoutes(app, store);
  registerMetaRoutes(app, config);
  registerAppsRoutes(app);

  // Explicit OPTIONS fallback so preflight never degrades into a 404; all
  // preflight headers are attached by the CORS hook above.
  app.options('/*', async (_request, reply) => {
    reply.code(204).send();
  });

  registerTerminalWs(app, store, config);

  return app;
}
