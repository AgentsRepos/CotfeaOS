/**
 * Component manifest registry (build-time scan result).
 *
 * The real component's manifest is imported as JSON (Vite inlines it at build
 * time), so there is a single source of truth: apps/terminal/manifest.json.
 * Its `entry` is loaded at runtime with a dynamic import by the WindowManager.
 *
 * The four "soon" entries are icon-only placeholders. They are NEVER opened as
 * windows and NEVER trigger an /api request (AC-15): Desktop.vue shows a toast
 * for them and does not call windowManager.openApp or fetchApi.
 */
import terminalManifestJson from '../../terminal/manifest.json'

export interface AppManifestWindow {
  defaultWidth: number
  defaultHeight: number
  defaultX: number
  defaultY: number
  maximizable: boolean
  minimizable: boolean
  singleton: boolean
}

export interface AppManifest {
  id: string
  name: { en: string; 'zh-CN': string }
  version: string
  icon: string
  entry: string
  route: string
  apiNamespace: string
  backend: string
  permissions: string[]
  status: 'active' | 'soon'
  kind: 'window' | 'placeholder'
  window: AppManifestWindow
}

export interface AppDescriptor {
  appId: string
  title: string
  nameEn: string
  icon: string
  entry: string
  route: string
  apiNamespace: string
  backend: string
  permissions: string[]
  status: 'active' | 'soon'
  kind: 'window' | 'placeholder'
  window: AppManifestWindow
}

function fromManifest(manifest: AppManifest): AppDescriptor {
  return {
    appId: manifest.id,
    title: manifest.name['zh-CN'] || manifest.name.en,
    nameEn: manifest.name.en,
    icon: manifest.icon,
    entry: manifest.entry,
    route: manifest.route,
    apiNamespace: manifest.apiNamespace,
    backend: manifest.backend,
    permissions: manifest.permissions,
    status: manifest.status,
    kind: manifest.kind,
    window: manifest.window,
  }
}

/** Placeholders still carry full manifest fields for contract completeness. */
function placeholder(
  id: string,
  en: string,
  zhCN: string,
  icon: string,
): AppDescriptor {
  return {
    appId: id,
    title: zhCN,
    nameEn: en,
    icon,
    entry: '',
    route: `/apps/${id}`,
    apiNamespace: id,
    backend: `/api/${id}/v1`,
    permissions: [],
    status: 'soon',
    kind: 'placeholder',
    window: {
      defaultWidth: 720,
      defaultHeight: 460,
      defaultX: 160,
      defaultY: 120,
      maximizable: true,
      minimizable: true,
      singleton: false,
    },
  }
}

export const APPS: AppDescriptor[] = [
  fromManifest(terminalManifestJson as AppManifest),
  placeholder('settings', 'Settings', '系统设置', 'settings'),
  placeholder('files', 'Files', '文件管理', 'files'),
  placeholder('downloads', 'Downloads', '下载管理', 'downloads'),
  placeholder('app-manager', 'App Manager', '应用管理', 'apps'),
]

export function getAppDescriptor(appId: string): AppDescriptor | null {
  return APPS.find((app) => app.appId === appId) ?? null
}

/** Inline SVG path sets (no external images, no emoji, CSP-safe). */
export const ICON_PATHS: Record<string, string[]> = {
  terminal: [
    'M3 4.5h18v15H3z',
    'M6.5 9.5l3 3-3 3',
    'M12 15.5h5',
  ],
  settings: [
    'M12 8.5a3.5 3.5 0 1 0 0 7 3.5 3.5 0 0 0 0-7z',
    'M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3M5.2 5.2l2.1 2.1M16.7 16.7l2.1 2.1M18.8 5.2l-2.1 2.1M7.3 16.7l-2.1 2.1',
  ],
  files: [
    'M3 5.5h6.5l2 2H21v11H3z',
    'M3 9h18',
  ],
  downloads: [
    'M12 3v11',
    'M8 11l4 4 4-4',
    'M4 19h16',
  ],
  apps: [
    'M4 4h6.5v6.5H4z',
    'M13.5 4H20v6.5h-6.5z',
    'M4 13.5h6.5V20H4z',
    'M13.5 13.5H20V20h-6.5z',
  ],
}

export function getIconPaths(icon: string): string[] {
  return ICON_PATHS[icon] ?? ICON_PATHS.apps
}
