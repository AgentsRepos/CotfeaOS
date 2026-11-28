import { loadConfig } from './config.js';
import { buildApp } from './app.js';

async function main(): Promise<void> {
  const config = loadConfig();
  const app = await buildApp(config);
  // Loopback only by default (127.0.0.1:8081). config.host may override it;
  // exposing the service is the operator's reverse proxy, not this process.
  // Node is an external runtime dependency; no executable path is hardcoded.
  await app.listen({ host: config.host, port: config.port });
}

main().catch((err: unknown) => {
  // Never print credentials or request data.
  process.stderr.write(`[cotfea-server] failed to start: ${(err as Error).message}\n`);
  process.exitCode = 1;
});
