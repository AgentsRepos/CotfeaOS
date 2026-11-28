<script setup lang="ts">
/**
 * Window shell (framework layer, NOT an app component).
 *
 * - Three titlebar buttons drive real state transitions in the Pinia registry.
 * - Dragging writes ONLY a DOM transform per animation frame; the final x/y is
 *   committed to the registry once on pointerup. No per-frame reactive writes.
 * - Clicking anywhere on the window raises it (activeId + increasing z-index).
 * - `v-show` keeps the mounted component alive while minimized; Vue removes the
 *   whole shell only when the instance is closed (onBeforeUnmount -> unmount).
 */
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useWindowStore } from '../stores/window'
import { windowManager } from './registry'

const props = defineProps<{ windowId: string }>()

const store = useWindowStore()
const instance = computed(() => store.get(props.windowId))

const rootEl = ref<HTMLElement | null>(null)
const bodyEl = ref<HTMLElement | null>(null)

const isActive = computed(() => store.activeId === props.windowId)
const isMaximized = computed(() => instance.value?.state === 'maximized')

const frameStyle = computed(() => {
  const win = instance.value
  if (!win) return {}
  const base: Record<string, string | number> = { zIndex: win.z }
  if (win.state === 'maximized') {
    // Fill exactly the desktop stage (the stage is the positioning context).
    return { ...base, left: '0px', top: '0px', width: '100%', height: '100%' }
  }
  return {
    ...base,
    left: `${win.rect.x}px`,
    top: `${win.rect.y}px`,
    width: `${win.rect.width}px`,
    height: `${win.rect.height}px`,
  }
})

function onWindowPointerDown(): void {
  // Any click on the window (including the titlebar) brings it to the front.
  store.focus(props.windowId)
}

interface DragState {
  pointerId: number
  startClientX: number
  startClientY: number
  baseX: number
  baseY: number
  lastX: number
  lastY: number
  raf: number
}

let drag: DragState | null = null

function onDragStart(event: PointerEvent): void {
  const win = instance.value
  if (!win || win.state !== 'normal' || event.button !== 0) return
  event.preventDefault()
  store.focus(props.windowId)
  drag = {
    pointerId: event.pointerId,
    startClientX: event.clientX,
    startClientY: event.clientY,
    baseX: win.rect.x,
    baseY: win.rect.y,
    lastX: event.clientX,
    lastY: event.clientY,
    raf: 0,
  }
  window.addEventListener('pointermove', onDragMove)
  window.addEventListener('pointerup', onDragEnd)
  window.addEventListener('pointercancel', onDragEnd)
}

function onDragMove(event: PointerEvent): void {
  if (!drag || event.pointerId !== drag.pointerId) return
  drag.lastX = event.clientX
  drag.lastY = event.clientY
  if (drag.raf) return
  // Throttle DOM writes to one per frame; Pinia is untouched during the drag.
  drag.raf = requestAnimationFrame(() => {
    if (!drag) return
    drag.raf = 0
    const dx = drag.lastX - drag.startClientX
    const dy = drag.lastY - drag.startClientY
    if (rootEl.value) {
      rootEl.value.style.transform = `translate3d(${dx}px, ${dy}px, 0)`
    }
  })
}

function onDragEnd(event: PointerEvent): void {
  if (!drag || event.pointerId !== drag.pointerId) return
  const finished = drag
  drag = null
  window.removeEventListener('pointermove', onDragMove)
  window.removeEventListener('pointerup', onDragEnd)
  window.removeEventListener('pointercancel', onDragEnd)
  if (finished.raf) cancelAnimationFrame(finished.raf)

  const dx = finished.lastX - finished.startClientX
  const dy = finished.lastY - finished.startClientY
  const stageW = rootEl.value?.parentElement?.clientWidth ?? window.innerWidth
  const stageH = rootEl.value?.parentElement?.clientHeight ?? window.innerHeight
  // Keep at least the titlebar inside the stage so a window can never be lost.
  const x = Math.min(Math.max(0, finished.baseX + dx), Math.max(0, stageW - 90))
  const y = Math.min(Math.max(0, finished.baseY + dy), Math.max(0, stageH - 40))

  if (rootEl.value) {
    rootEl.value.style.transform = 'none'
    // Mirror the committed position immediately so Vue's next style patch is a
    // no-op and the window does not visibly jump on pointerup.
    rootEl.value.style.left = `${x}px`
    rootEl.value.style.top = `${y}px`
  }
  // ONE registry write for the whole drag (AC-12).
  store.commitPosition(props.windowId, Math.round(x), Math.round(y))
}

function onMaximize(): void {
  const win = instance.value
  if (!win) return
  if (win.state === 'maximized') store.restore(props.windowId)
  else store.maximize(props.windowId)
}

function onMinimize(): void {
  store.minimize(props.windowId)
}

function onClose(): void {
  // closeWindow unmounts the component first, then removes the registry entry.
  windowManager.closeWindow(props.windowId)
}

onMounted(() => {
  if (bodyEl.value) windowManager.attachContainer(props.windowId, bodyEl.value)
})

onBeforeUnmount(() => {
  // Safety net for a whole-desktop teardown (logout / server switch).
  windowManager.unmountComponent(props.windowId)
})
</script>

<template>
  <div
    v-if="instance"
    v-show="instance.state !== 'minimized'"
    ref="rootEl"
    class="window"
    :class="{ 'is-active': isActive, 'is-maximized': isMaximized }"
    :style="frameStyle"
    @pointerdown="onWindowPointerDown"
  >
    <div class="titlebar">
      <svg class="wicon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4">
        <rect x="1.5" y="2.5" width="13" height="11" rx="1.8" />
        <path d="M4 6.5l2.2 2L4 10.5M8 10.5h3.5" />
      </svg>
      <span class="wtitle">{{ instance.title }}</span>
      <span class="wsub">#{{ instance.windowId }}</span>
      <!-- The drag zone is the ONLY pointer-down surface that starts a move. -->
      <div class="drag-zone" @pointerdown="onDragStart"></div>
      <div class="wcontrols">
        <button
          class="wbtn"
          type="button"
          title="最小化 / Minimize"
          aria-label="Minimize"
          @click.stop="onMinimize"
        >
          <svg viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.5">
            <path d="M2.5 9.5h9" />
          </svg>
        </button>
        <button
          class="wbtn"
          type="button"
          :title="isMaximized ? '还原 / Restore' : '最大化 / Maximize'"
          :aria-label="isMaximized ? 'Restore' : 'Maximize'"
          @click.stop="onMaximize"
        >
          <svg v-if="!isMaximized" viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.4">
            <rect x="2.5" y="2.5" width="9" height="9" rx="1" />
          </svg>
          <svg v-else viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.4">
            <rect x="2.5" y="4.5" width="7" height="7" rx="1" />
            <path d="M4.5 4.5V2.8a.8.8 0 0 1 .8-.8h6.4a.8.8 0 0 1 .8.8v6.4a.8.8 0 0 1-.8.8h-1.7" />
          </svg>
        </button>
        <button
          class="wbtn close"
          type="button"
          title="关闭 / Close"
          aria-label="Close"
          @click.stop="onClose"
        >
          <svg viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.5">
            <path d="M3 3l8 8M11 3l-8 8" />
          </svg>
        </button>
      </div>
    </div>
    <!-- Kept in the DOM while minimized; the component's WS/xterm stays alive. -->
    <div ref="bodyEl" class="window-body"></div>
  </div>
</template>
