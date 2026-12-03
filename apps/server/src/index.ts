import { ROOT_REFUSAL_EXIT, loadConfig, runningAsRoot } from './config.js';
import { buildApp } from './app.js';

async function main(): Promise<void> {
  // Identity is whoever started this process (systemctl --user). Root is refused
  // so a sudo systemctl --user cannot turn the terminal into a root shell.
  if (runningAsRoot()) {
    process.stderr.write(
      '[cotfea-server] refusing to run as root. Start it with systemctl --user as the normal user who should own the process and the terminal shell.\n',
    );
    process.exit(ROOT_REFUSAL_EXIT);
  }
  const nodeMajor = Number(process.versions.node.split('.')[0]);
  if (!Number.isInteger(nodeMajor) || nodeMajor < 18) {
    process.stderr.write(
      `[cotfea-server] Node.js ${process.versions.node} is older than 18. The account that runs systemctl --user must provide Node.js >= 18 (PATH, nvm, fnm, volta, asdf, nodenv, n, or mise).\n`,
    );
    process.exit(ROOT_REFUSAL_EXIT);
  }
  const config = loadConfig();
  const app = await buildApp(config);
  // Loopback only by default (127.0.0.1:8081). config.host may override it;
  // exposing the service is the operator's reverse proxy, not this process.
  // Node is an external runtime dependency; no executable path is hardcoded.
  await app.listen(config.host, config.port);
}

main().catch((err: unknown) => {
  // Never print credentials or request data.
  process.stderr.write(`[cotfea-server] failed to start: ${(err as Error).message}\n`);
  process.exitCode = 1;
});
