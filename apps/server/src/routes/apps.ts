import { PATHS } from '../config.js';
import type { ApiApp } from '../http.js';
import { requireAuth } from '../plugins/auth.js';
import { ok } from '../schemas/index.js';

/** Terminal is the one active component; the other four are placeholders. */
export function registerAppsRoutes(app: ApiApp): void {
  app.get(PATHS.apps, (c) => {
    requireAuth(c);
    return c.json(
      ok({
        apps: [
          { id: 'terminal', name: 'Terminal', status: 'active', kind: 'window' },
          { id: 'settings', name: 'Settings', status: 'placeholder', kind: 'placeholder' },
          { id: 'files', name: 'Files', status: 'placeholder', kind: 'placeholder' },
          { id: 'downloads', name: 'Downloads', status: 'placeholder', kind: 'placeholder' },
          { id: 'app-manager', name: 'App Manager', status: 'placeholder', kind: 'placeholder' },
        ],
      }),
    );
  });
}
