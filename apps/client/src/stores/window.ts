/**
 * Pinia-owned, in-memory instance registry (the ONE source of truth for windows).
 *
 * The registry holds one entry per `windowId`. It owns geometry (x/y/width/height),
 * four-state state machine values, `prevState` / `prevRect`, `activeId` and the
 * monotonically increasing `nextZ`. Nothing here is persisted: window layout
 * persistence across reloads is explicitly a later enhancement.
 *
 * Components never touch this store: they only read `ctx.window` handed out by
 * the framework-layer WindowManager (`window-manager/registry.ts`).
 */
import { computed, ref } from 'vue'
import { defineStore } from 'pinia'
import {
  transition,
  type RestorableState,
  type WindowRect,
  type WindowState,
} from '../window-manager/state-machine'

/** Minimal description supplied by apps-registry when a window is opened. */
export interface WindowSource {
  appId: string
  title: string
  icon: string
  entry: string
  window: {
    defaultWidth: number
    defaultHeight: number
    defaultX: number
    defaultY: number
    maximizable: boolean
    minimizable: boolean
  }
}

export interface WindowInstance {
  windowId: string
  appId: string
  serverId: string
  title: string
  icon: string
  state: WindowState
  /** State to return to when restored from the Dock. */
  prevState: RestorableState | null
  /** Committed geometry (only written on pointerup, never per drag frame). */
  rect: WindowRect
  /** Geometry snapshot taken before maximizing, used by restore. */
  prevRect: WindowRect | null
  z: number
}

export type StateListener = (state: WindowState, prev: WindowState) => void

// Listener sets are plain in-memory maps, never persisted and never reactive:
// they are framework plumbing, not window state.
const listeners = new Map<string, Set<StateListener>>()

function notify(windowId: string, next: WindowState, prev: WindowState): void {
  const set = listeners.get(windowId)
  if (!set) return
  for (const cb of [...set]) {
    try {
      cb(next, prev)
    } catch {
      /* a component listener must not break the WindowManager */
    }
  }
}

export const useWindowStore = defineStore('cotfea-windows', () => {
  const instances = ref<Record<string, WindowInstance>>({})
  const activeId = ref<string | null>(null)
  /** Monotonic z-index counter; raised on every focus / open / dock restore. */
  const nextZ = ref(10)

  const list = computed<WindowInstance[]>(() =>
    Object.values(instances.value).sort((a, b) => a.z - b.z),
  )
  const count = computed<number>(() => Object.keys(instances.value).length)

  function get(windowId: string): WindowInstance | null {
    return instances.value[windowId] ?? null
  }

  function patch(windowId: string, partial: Partial<WindowInstance>): void {
    const current = instances.value[windowId]
    if (!current) return
    instances.value[windowId] = { ...current, ...partial }
    // Reassign so computed list/count always re-evaluate even for deep fields.
    instances.value = { ...instances.value }
  }

  function bumpZ(): number {
    nextZ.value += 1
    return nextZ.value
  }

  /** Create and register a brand-new instance (multi-open, AC-12). */
  function open(source: WindowSource, serverId: string, windowId: string): WindowInstance {
    const instance: WindowInstance = {
      windowId,
      appId: source.appId,
      serverId,
      title: source.title,
      icon: source.icon,
      state: 'normal',
      prevState: null,
      rect: {
        x: source.window.defaultX,
        y: source.window.defaultY,
        width: source.window.defaultWidth,
        height: source.window.defaultHeight,
      },
      prevRect: null,
      z: bumpZ(),
    }
    instances.value[windowId] = instance
    instances.value = { ...instances.value }
    activeId.value = windowId
    notify(windowId, 'normal', 'normal')
    return instance
  }

  /** Raise a window to the top and mark it active (stacking / focus, AC-13). */
  function focus(windowId: string): void {
    const instance = get(windowId)
    if (!instance || instance.state === 'closed') return
    patch(windowId, { z: bumpZ() })
    activeId.value = windowId
  }

  function maximize(windowId: string): void {
    const instance = get(windowId)
    if (!instance || instance.state !== 'normal') return
    const next = transition({ state: instance.state, prevState: instance.prevState }, 'maximize')
    // Snapshot the current rect so restore can put the window exactly back.
    patch(windowId, {
      state: next.state,
      prevState: next.prevState,
      prevRect: { ...instance.rect },
    })
    notify(windowId, next.state, instance.state)
    focus(windowId)
  }

  function restore(windowId: string): void {
    const instance = get(windowId)
    if (!instance || instance.state !== 'maximized') return
    const next = transition({ state: instance.state, prevState: instance.prevState }, 'restore')
    patch(windowId, {
      state: next.state,
      prevState: next.prevState,
      rect: instance.prevRect ? { ...instance.prevRect } : instance.rect,
      prevRect: null,
    })
    notify(windowId, next.state, instance.state)
    focus(windowId)
  }

  function minimize(windowId: string): void {
    const instance = get(windowId)
    if (!instance) return
    if (instance.state !== 'normal' && instance.state !== 'maximized') return
    const next = transition({ state: instance.state, prevState: instance.prevState }, 'minimize')
    // v-show keeps the component instance (and its xterm.js / WebSocket) alive.
    patch(windowId, { state: next.state, prevState: next.prevState })
    notify(windowId, next.state, instance.state)
    // The minimized window is no longer active; pick the topmost remaining one.
    retargetActive()
  }

  /** Dock restore: inverse of minimize, no new instance (AC-13). */
  function restoreFromDock(windowId: string): void {
    const instance = get(windowId)
    if (!instance || instance.state !== 'minimized') return
    const next = transition({ state: instance.state, prevState: instance.prevState }, 'dockRestore')
    patch(windowId, { state: next.state, prevState: next.prevState })
    notify(windowId, next.state, instance.state)
    focus(windowId)
  }

  /**
   * Clicking a Dock item: restore a minimized window, re-minimize the currently
   * focused window, or just raise another window. Never creates an instance.
   */
  function activateFromDock(windowId: string): void {
    const instance = get(windowId)
    if (!instance) return
    if (instance.state === 'minimized') {
      restoreFromDock(windowId)
      return
    }
    if (activeId.value === windowId) {
      minimize(windowId)
      return
    }
    focus(windowId)
  }

  /** Commit final drag coordinates once, on pointerup (AC-12). */
  function commitPosition(windowId: string, x: number, y: number): void {
    const instance = get(windowId)
    if (!instance || instance.state !== 'normal') return
    patch(windowId, { rect: { ...instance.rect, x, y } })
  }

  /** Only `closed` removes an instance from the registry; caller then unmounts. */
  function close(windowId: string): void {
    const instance = get(windowId)
    if (!instance) return
    const before = instance.state
    const next = transition({ state: before, prevState: instance.prevState }, 'close')
    // Notify listeners of `closed` before dropping the entry.
    patch(windowId, { state: next.state, prevState: next.prevState })
    notify(windowId, 'closed', before)
    delete instances.value[windowId]
    instances.value = { ...instances.value }
    listeners.delete(windowId)
    if (activeId.value === windowId) retargetActive()
  }

  /** Drop every window (logout / server switch): caller unmounts each component. */
  function clearAll(): string[] {
    const ids = Object.keys(instances.value)
    for (const id of ids) {
      const instance = instances.value[id]
      if (instance) notify(id, 'closed', instance.state)
      listeners.delete(id)
    }
    instances.value = {}
    activeId.value = null
    return ids
  }

  function retargetActive(): void {
    const remaining = Object.values(instances.value)
      .filter((w) => w.state !== 'minimized' && w.state !== 'closed')
      .sort((a, b) => b.z - a.z)
    activeId.value = remaining[0]?.windowId ?? null
  }

  function onStateChange(windowId: string, cb: StateListener): () => void {
    let set = listeners.get(windowId)
    if (!set) {
      set = new Set<StateListener>()
      listeners.set(windowId, set)
    }
    set.add(cb)
    return () => {
      set?.delete(cb)
      if (set && set.size === 0) listeners.delete(windowId)
    }
  }

  return {
    instances,
    activeId,
    nextZ,
    list,
    count,
    get,
    open,
    focus,
    maximize,
    restore,
    minimize,
    restoreFromDock,
    activateFromDock,
    commitPosition,
    close,
    clearAll,
    onStateChange,
  }
})
