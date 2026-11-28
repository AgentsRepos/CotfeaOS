/**
 * Pure four-state window state machine (framework layer).
 *
 *   normal   <-> maximized          (maximize / restore)
 *   normal | maximized -> minimized (minimize, remembers prevState)
 *   minimized -> prevState          (dockRestore, from the taskbar / Dock)
 *   any -> closed                   (close: unregister + unmount)
 *
 * `minimized` is NOT a terminal state: the Dock restores it by the inverse of
 * minimize. Only `closed` destroys the instance. This module has no Vue / Pinia
 * dependency so the transition table can be checked statically and exhaustively.
 */

export type WindowState = 'normal' | 'maximized' | 'minimized' | 'closed'

export const WINDOW_STATES: readonly WindowState[] = [
  'normal',
  'maximized',
  'minimized',
  'closed',
]

export type WindowAction =
  | 'maximize'
  | 'restore'
  | 'minimize'
  | 'dockRestore'
  | 'close'

/** State before minimizing; only `normal` / `maximized` are restorable. */
export type RestorableState = 'normal' | 'maximized'

export interface WindowStateSnapshot {
  state: WindowState
  prevState: RestorableState | null
}

export interface WindowRect {
  x: number
  y: number
  width: number
  height: number
}

/**
 * Compute the next snapshot for an action. An illegal / redundant transition is a
 * no-op (returns the same snapshot values), never an error: the WindowManager
 * decides whether to notify listeners or snapshot a rect.
 */
export function transition(
  current: WindowStateSnapshot,
  action: WindowAction,
): WindowStateSnapshot {
  const { state, prevState } = current
  switch (action) {
    case 'maximize':
      // Only a normal window can be maximized. A minimized window is restored
      // through the Dock first; restoring then maximizing is two explicit steps.
      return state === 'normal'
        ? { state: 'maximized', prevState }
        : { state, prevState }

    case 'restore':
      return state === 'maximized'
        ? { state: 'normal', prevState }
        : { state, prevState }

    case 'minimize':
      return state === 'normal' || state === 'maximized'
        ? { state: 'minimized', prevState: state }
        : { state, prevState }

    case 'dockRestore':
      // Inverse of minimize: go back to the exact state we came from, no new
      // instance, no new rect. The Dock is the only restore entry point.
      return state === 'minimized'
        ? { state: prevState ?? 'normal', prevState: null }
        : { state, prevState }

    case 'close':
      return { state: 'closed', prevState: null }

    default: {
      const exhaustive: never = action
      return exhaustive
    }
  }
}

export function isVisible(state: WindowState): boolean {
  return state !== 'minimized' && state !== 'closed'
}

export function isTerminal(state: WindowState): boolean {
  return state === 'closed'
}
