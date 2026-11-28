/**
 * Framework-layer WindowManager facade.
 *
 * The Pinia store (stores/window.ts) owns all window state; this module wires it
 * to the component lifecycle: it creates windowIds, loads a component bundle
 * from its manifest `entry`, builds the read-only `ctx` handed to the component,
 * and guarantees that `closed` triggers `unmount()` while `minimized` does not.
 *
 * Runtime handles (module + DOM container) are kept in a plain in-memory Map,
 * never in Pinia and never persisted: proxies for HTMLElement / ES modules must
 * not become reactive, and window layout persistence is a later enhancement.
 */
import { fetchApi, type FetchApiOptions } from '../connection/api'
import {
  getBaseUrl,
  getToken as readToken,
} from '../connection/registry'
import { getAppDescriptor } from '../apps-registry'
import {
  useWindowStore,
  type StateListener,
  type WindowSource,
} from '../stores/window'
import type { WindowState } from './state-machine'

/** What an app component sees. It can never set stacking, focus, geometry or z. */
export interface WindowController {
  readonly id: string
  readonly state: WindowState
  maximize(): void
  restore(): void
  minimize(): void
  close(): void
  onStateChange(cb: StateListener): () => void
}

export interface ComponentContext {
  readonly serverId: string
  /** Normalized server origin, used to build the terminal WS endpoint. */
  readonly serverBaseUrl: string
  /**
   * Read the current serverId-keyed credential. Needed ONLY because the
   * terminal WS handshake authenticates with a first-frame message: the token
   * must be available to the component, but never in a URL / query / log.
   */
  getToken(): string | null
  readonly window: WindowController
  /** Bound to serverId; attaches the Bearer token automatically. */
  fetchApi<T>(path: string, options?: FetchApiOptions): Promise<T>
}

export interface ComponentModule {
  mount(el: HTMLElement, ctx: ComponentContext): void
  /** Optional windowId keeps multi-open working; omitting it unmounts all. */
  unmount(windowId?: string): void
}

interface WindowHandle {
  windowId: string
  module: ComponentModule | null
  container: HTMLElement | null
  disposed: boolean
  resolvers: Array<(el: HTMLElement) => void>
}

const handles = new Map<string, WindowHandle>()
const moduleCache = new Map<string, Promise<ComponentModule>>()
let sequence = 0

/** Runtime ESM load of a component bundle. No build-time dependency on the app. */
function loadModule(entry: string): Promise<ComponentModule> {
  let pending = moduleCache.get(entry)
  if (!pending) {
    pending = import(/* @vite-ignore */ entry).then((mod: unknown) => {
      const raw = mod as ComponentModule & { default?: ComponentModule }
      const component = (raw.default ?? raw) as ComponentModule
      if (
        typeof component.mount !== 'function' ||
        typeof component.unmount !== 'function'
      ) {
        throw new Error('INVALID_COMPONENT_MODULE')
      }
      return component
    })
    moduleCache.set(entry, pending)
  }
  return pending
}

function waitForContainer(windowId: string): Promise<HTMLElement> {
  const handle = handles.get(windowId)
  if (!handle) return Promise.reject(new Error('WINDOW_GONE'))
  if (handle.container) return Promise.resolve(handle.container)
  return new Promise<HTMLElement>((resolve) => {
    handle.resolvers.push(resolve)
  })
}

/** Called by WindowHost once its body element exists. */
function attachContainer(windowId: string, el: HTMLElement): void {
  const handle = handles.get(windowId)
  if (!handle) return
  handle.container = el
  for (const resolve of handle.resolvers.splice(0)) resolve(el)
}

function createContext(windowId: string, serverId: string): ComponentContext {
  const store = useWindowStore()
  return {
    serverId,
    serverBaseUrl: getBaseUrl(serverId) ?? '',
    getToken: () => readToken(serverId),
    window: {
      get id() {
        return windowId
      },
      // Read-only, always resolved from the framework's registry.
      get state(): WindowState {
        return store.get(windowId)?.state ?? 'closed'
      },
      maximize: () => store.maximize(windowId),
      restore: () => store.restore(windowId),
      minimize: () => store.minimize(windowId),
      close: () => closeWindow(windowId),
      onStateChange: (cb: StateListener) => store.onStateChange(windowId, cb),
    },
    fetchApi: <T,>(path: string, options?: FetchApiOptions): Promise<T> =>
      fetchApi<T>(serverId, path, options),
  }
}

/** Idempotent component teardown (also the WindowHost unmount fallback). */
function unmountComponent(windowId: string): void {
  const handle = handles.get(windowId)
  if (!handle || handle.disposed) return
  handle.disposed = true
  try {
    handle.module?.unmount(windowId)
  } catch {
    /* a component teardown error must not block registry cleanup */
  }
  handles.delete(windowId)
}

/** Only `closed` reaches here: unmount the component, then drop the instance. */
function closeWindow(windowId: string): void {
  unmountComponent(windowId)
  useWindowStore().close(windowId)
}

/** Logout / server switch: close every window (terminal closes its WS). */
function closeAll(): void {
  for (const windowId of [...handles.keys()]) unmountComponent(windowId)
  useWindowStore().clearAll()
  sequence = 0
}

/**
 * Open a new instance for an app. Repeated calls always create a new windowId
 * (AC-12 multi-open); `singleton` manifests are rejected by the caller.
 */
async function openApp(appId: string, serverId: string): Promise<string> {
  const descriptor = getAppDescriptor(appId)
  if (!descriptor || descriptor.kind !== 'window' || descriptor.status !== 'active') {
    throw new Error('APP_NOT_OPENABLE')
  }

  const store = useWindowStore()
  const windowId = `w-${++sequence}`
  const source: WindowSource = {
    appId: descriptor.appId,
    title: descriptor.title,
    icon: descriptor.icon,
    entry: descriptor.entry,
    window: descriptor.window,
  }
  store.open(source, serverId, windowId)
  handles.set(windowId, {
    windowId,
    module: null,
    container: null,
    disposed: false,
    resolvers: [],
  })

  try {
    const component = await loadModule(descriptor.entry)
    const handle = handles.get(windowId)
    if (!handle || handle.disposed || !store.get(windowId)) return windowId
    handle.module = component
    const container = await waitForContainer(windowId)
    if (handle.disposed || !store.get(windowId)) return windowId
    component.mount(container, createContext(windowId, serverId))
  } catch (err) {
    // A component that cannot be loaded must not leave a dead window behind.
    unmountComponent(windowId)
    store.close(windowId)
    throw err
  }
  return windowId
}

export const windowManager = {
  openApp,
  closeWindow,
  closeAll,
  attachContainer,
  unmountComponent,
  focus: (windowId: string) => useWindowStore().focus(windowId),
}
