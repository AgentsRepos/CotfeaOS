<script setup lang="ts">
/**
 * Root shell: startup probe, front-end route guard, and session lifecycle.
 *
 * Startup: probe GET /api/_core/v1/setup/status -> not initialized => /setup;
 * otherwise require a serverId-keyed token and verify it with /auth/me before
 * showing the desktop. A 401 on any authenticated request clears that
 * serverId's credential and dispatches AUTH_LOST_EVENT, handled here by closing
 * every window (terminal closes its WS) and returning to login.
 */
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import Setup from './views/Setup.vue'
import Login from './views/Login.vue'
import Desktop from './views/Desktop.vue'
import { AUTH_LOST_EVENT, getMe, getSetupStatus, logout } from './connection/api'
import {
  clearCredentials,
  getActiveServerId,
  getActiveUsername,
  getBaseUrl,
  hasCredentials,
} from './connection/registry'
import { windowManager } from './window-manager/registry'

type View = 'boot' | 'setup' | 'login' | 'desktop'
const VIEWS: View[] = ['setup', 'login', 'desktop']

const view = ref<View>('boot')
const username = ref('')
const notice = ref('')
const activeServerId = computed(() => getActiveServerId() ?? '')

function go(next: View): void {
  view.value = next
  const hash = `#/${next}`
  if (window.location.hash !== hash) window.location.hash = hash
}

function onHashChange(): void {
  const raw = window.location.hash.replace(/^#\/?/, '') as View
  // Front-end guard: the desktop route is never reachable without credentials.
  if (raw === 'desktop' && !hasCredentials(getActiveServerId())) {
    go('login')
    return
  }
  if (VIEWS.includes(raw) && raw !== view.value) view.value = raw
}

async function bootstrap(): Promise<void> {
  const serverId = getActiveServerId()
  if (!serverId || !getBaseUrl(serverId)) {
    // Only manual step in the product: type the server address once.
    go('login')
    return
  }

  let initialized = false
  try {
    const status = await getSetupStatus(serverId)
    initialized = Boolean(status.initialized)
  } catch {
    // A failed public probe leaves the login view, where the address can be
    // corrected and retried. No business data was requested.
    go('login')
    return
  }

  if (!initialized) {
    go('setup')
    return
  }
  if (!hasCredentials(serverId)) {
    go('login')
    return
  }
  try {
    const me = await getMe(serverId)
    username.value = me?.user?.username ?? getActiveUsername() ?? ''
    go('desktop')
  } catch {
    clearCredentials(serverId)
    go('login')
  }
}

function onAuthLost(): void {
  // A lost session must not leave any PTY/WS alive behind.
  windowManager.closeAll()
  notice.value = ''
  go('login')
}

function onSetupDone(name: string): void {
  username.value = name
  notice.value = '管理员已创建，请登录'
  go('login')
}

function onSetupAlready(): void {
  notice.value = '该 server 已完成初始化，请直接登录'
  go('login')
}

function onNeedSetup(): void {
  notice.value = ''
  go('setup')
}

function onConnected(name: string): void {
  username.value = name
  notice.value = ''
  go('desktop')
}

async function onLogout(): Promise<void> {
  const serverId = getActiveServerId()
  // Close all windows first: terminal unmount -> WS close -> server kills PTY.
  windowManager.closeAll()
  if (serverId) {
    try {
      await logout(serverId)
    } catch {
      // Even if the server call fails, the local credential MUST be cleared.
    }
    clearCredentials(serverId)
  }
  notice.value = '已登出'
  go('login')
}

onMounted(() => {
  window.addEventListener('hashchange', onHashChange)
  window.addEventListener(AUTH_LOST_EVENT, onAuthLost)
  void bootstrap()
})

onBeforeUnmount(() => {
  window.removeEventListener('hashchange', onHashChange)
  window.removeEventListener(AUTH_LOST_EVENT, onAuthLost)
})
</script>

<template>
  <div v-if="view === 'boot'" class="view-full">
    <div class="boot-hint">CotfeaOS 正在连接…</div>
  </div>
  <Setup v-else-if="view === 'setup'" @done="onSetupDone" @already="onSetupAlready" />
  <Login
    v-else-if="view === 'login'"
    :initial-username="username"
    :notice="notice"
    @connected="onConnected"
    @need-setup="onNeedSetup"
  />
  <Desktop
    v-else
    :username="username"
    :server-id="activeServerId"
    @logout="onLogout"
  />
</template>
