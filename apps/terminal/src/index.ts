/**
 * CotfeaOS component entry contract: `mount(el, ctx)` / `unmount()`.
 *
 * The component is framework-agnostic about window state: it only reads
 * `ctx.window` (state + onStateChange) and never manages stacking, focus,
 * geometry or z-index. Those belong to the client's WindowManager.
 *
 * Multi-open (AC-12): each window gets its own Vue app keyed by ctx.window.id.
 * `unmount(windowId)` tears down exactly that instance; `unmount()` with no
 * argument is the whole-desktop teardown fallback (logout / server switch).
 */
import { createApp, type App as VueApp } from 'vue'
import Terminal from './Terminal.vue'

export type WindowState = 'normal' | 'maximized' | 'minimized' | 'closed'

/** Read-only view of the window plus the actions the component may request. */
export interface ComponentWindow {
  readonly id: string
  readonly state: WindowState
  maximize(): void
  restore(): void
  minimize(): void
  close(): void
  onStateChange(cb: (state: WindowState, prev: WindowState) => void): () => void
}

/**
 * Context supplied by the client framework. Kept structurally compatible with
 * apps/client/src/window-manager/registry.ts without importing it (this is an
 * independently buildable project).
 */
export interface ComponentContext {
  readonly serverId: string
  /** Normalized server origin used to build the WS endpoint. */
  readonly serverBaseUrl: string
  /** serverId-keyed token, ONLY for the WS first-frame auth message. */
  getToken(): string | null
  readonly window: ComponentWindow
  /** Bound to serverId, auto-attaches the Bearer token. Not used by the terminal. */
  fetchApi<T>(path: string, options?: { auth?: boolean } & RequestInit): Promise<T>
}

interface MountedInstance {
  el: HTMLElement
  app: VueApp
}

const mounted = new Map<string, MountedInstance>()

export function mount(el: HTMLElement, ctx: ComponentContext): void {
  const windowId = ctx.window.id
  if (mounted.has(windowId)) return
  const app = createApp(Terminal, { ctx })
  app.mount(el)
  mounted.set(windowId, { el, app })
}

/**
 * Tear down one window (or all). This is the ONLY path that closes the terminal
 * WebSocket; minimizing keeps the instance mounted and the WS connected.
 */
export function unmount(windowId?: string): void {
  if (windowId) {
    const instance = mounted.get(windowId)
    if (!instance) return
    try {
      instance.app.unmount()
    } catch {
      /* ignore teardown errors */
    }
    mounted.delete(windowId)
    return
  }
  for (const [id, instance] of [...mounted]) {
    try {
      instance.app.unmount()
    } catch {
      /* ignore teardown errors */
    }
    mounted.delete(id)
  }
}
