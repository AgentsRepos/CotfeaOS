<script setup lang="ts">
/**
 * Desktop: topbar (clock / user menu / logout), wallpaper, app icons, window
 * container and the Dock (taskbar).
 *
 * The Dock is the minimize-restore entry point required by change 12: it lists
 * every non-closed window and calls store.activateFromDock(), which restores a
 * minimized window to its prevState/prevRect WITHOUT creating a new instance.
 */
import { onBeforeUnmount, onMounted, ref } from 'vue'
import WindowHost from '../window-manager/WindowHost.vue'
import { windowManager } from '../window-manager/registry'
import { useWindowStore } from '../stores/window'
import { APPS, getIconPaths, type AppDescriptor } from '../apps-registry'

const props = defineProps<{ username: string; serverId: string }>()
const emit = defineEmits<{ (e: 'logout'): void }>()

const store = useWindowStore()
const menuOpen = ref(false)
const clock = ref('')
let clockTimer = 0

interface Toast {
  id: number
  title: string
  sub: string
}
const toasts = ref<Toast[]>([])
const toastTimers: number[] = []
let toastSequence = 0

function updateClock(): void {
  clock.value = new Date().toLocaleString('zh-CN', {
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  })
}

function showToast(title: string, sub: string): void {
  const id = ++toastSequence
  toasts.value.push({ id, title, sub })
  toastTimers.push(
    window.setTimeout(() => {
      toasts.value = toasts.value.filter((t) => t.id !== id)
    }, 2600),
  )
}

/**
 * Icon click. Placeholders ONLY show a toast: no window is opened and no /api
 * request is made (AC-15). Real components go through the WindowManager.
 */
function onIconClick(app: AppDescriptor): void {
  menuOpen.value = false
  if (app.kind === 'placeholder' || app.status !== 'active') {
    showToast('即将上线', `${app.title}（${app.nameEn}）将在后续版本提供`)
    return
  }
  // Repeated clicks always open a new instance (multi-open, AC-12).
  void windowManager.openApp(app.appId, props.serverId).catch(() => {
    showToast('无法打开组件', `${app.title} 组件加载失败，请检查部署产物`)
  })
}

function onDockClick(windowId: string): void {
  // Restore minimized / re-minimize focused / raise others. Never creates a window.
  store.activateFromDock(windowId)
}

function onLogout(): void {
  menuOpen.value = false
  emit('logout')
}

onMounted(() => {
  updateClock()
  clockTimer = window.setInterval(updateClock, 15_000)
})

onBeforeUnmount(() => {
  window.clearInterval(clockTimer)
  for (const timer of toastTimers) window.clearTimeout(timer)
})
</script>

<template>
  <div class="desktop">
    <header class="topbar">
      <div class="brand"><span class="brand-mark"></span><span>CotfeaOS</span></div>
      <div class="spacer"></div>
      <span class="clock">{{ clock }}</span>
      <div class="user-menu">
        <button class="user-chip" type="button" @click.stop="menuOpen = !menuOpen">
          <span class="avatar">{{ (props.username || 'U').charAt(0).toUpperCase() }}</span>
          <span>{{ props.username || '未命名' }}</span>
        </button>
        <div v-if="menuOpen" class="user-dropdown">
          <div class="who">当前登录：{{ props.username || '未命名' }}</div>
          <button class="danger" type="button" @click="onLogout">登出</button>
        </div>
      </div>
    </header>

    <main class="desktop-stage" @click="menuOpen = false">
      <div class="desktop-icons">
        <button
          v-for="app in APPS"
          :key="app.appId"
          type="button"
          class="desk-icon"
          :class="{
            primary: app.kind === 'window' && app.status === 'active',
            soon: app.kind === 'placeholder',
          }"
          :title="app.nameEn"
          @click.stop="onIconClick(app)"
        >
          <span class="glyph">
            <svg
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              stroke-width="1.6"
              stroke-linecap="round"
              stroke-linejoin="round"
            >
              <path v-for="(d, i) in getIconPaths(app.icon)" :key="i" :d="d" />
            </svg>
          </span>
          <span>{{ app.title }}</span>
        </button>
      </div>

      <!-- All non-closed instances stay mounted; v-show hides minimized ones. -->
      <WindowHost
        v-for="win in store.list"
        :key="win.windowId"
        :window-id="win.windowId"
      />
    </main>

    <footer class="dock">
      <span class="dock-label">任务栏</span>
      <div class="dock-items">
        <button
          v-for="win in store.list"
          :key="win.windowId"
          type="button"
          class="dock-item"
          :class="{
            'is-active': store.activeId === win.windowId && win.state !== 'minimized',
            'is-minimized': win.state === 'minimized',
          }"
          :title="win.state === 'minimized' ? '点击恢复' : '点击置顶 / 再次点击最小化'"
          @click="onDockClick(win.windowId)"
        >
          <span class="dot"></span>
          <span class="label">{{ win.title }} · {{ win.windowId }}</span>
        </button>
        <span v-if="store.count === 0" class="dock-empty">暂无打开的窗口，点击桌面图标开始</span>
      </div>
      <span class="dock-count">窗口 {{ store.count }}</span>
    </footer>

    <div class="toast-layer">
      <div v-for="toast in toasts" :key="toast.id" class="toast">
        <span class="t-title">{{ toast.title }}</span>
        <span class="t-sub">{{ toast.sub }}</span>
      </div>
    </div>
  </div>
</template>
