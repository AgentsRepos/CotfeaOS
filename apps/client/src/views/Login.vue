<script setup lang="ts">
/**
 * Login for the currently selected server. Also owns the only manual setup step
 * of the whole product: typing the server address once. No server list / switch
 * UI and no SSO -- there is a single active serverId pointer this release.
 */
import { ref } from 'vue'
import {
  ApiError,
  describeError,
  getSetupStatus,
  login,
} from '../connection/api'
import {
  getActiveServerId,
  getBaseUrl,
  saveConnection,
  setActiveServerId,
  setCredentials,
} from '../connection/registry'

const props = defineProps<{
  initialUsername?: string
  notice?: string
}>()

const emit = defineEmits<{
  (e: 'connected', username: string): void
  (e: 'needSetup'): void
}>()

const activeId = getActiveServerId()
const address = ref(activeId ? (getBaseUrl(activeId) ?? '') : '')
const username = ref(props.initialUsername ?? '')
const password = ref('')
const busy = ref(false)
const message = ref('')
const ok = ref(false)

async function submit(): Promise<void> {
  if (busy.value) return
  message.value = ''
  ok.value = false

  let serverId: string
  try {
    // normalizeBaseUrl rejects paths, queries and embedded credentials, so no
    // secret can ever be smuggled into a request URL through this field.
    serverId = saveConnection(address.value)
  } catch {
    message.value = 'server 地址无效：请填写形如 http://<host>:8081 的地址（仅主机与端口）'
    return
  }
  setActiveServerId(serverId)

  busy.value = true
  try {
    const status = await getSetupStatus(serverId)
    if (!status.initialized) {
      emit('needSetup')
      return
    }
    const name = username.value.trim()
    const result = await login(serverId, name, password.value)
    if (!result || typeof result.token !== 'string' || !result.token) {
      throw new Error('NO_TOKEN_RETURNED')
    }
    // Long-lived token, stored per serverId and sent only in the Authorization
    // header. A reload keeps it (no expiry / no refresh).
    setCredentials(serverId, result.token, name || (result.user?.username ?? ''))
    ok.value = true
    emit('connected', name || (result.user?.username ?? ''))
  } catch (err) {
    if (err instanceof ApiError && err.code === 'NOT_INITIALIZED') {
      emit('needSetup')
      return
    }
    message.value = describeError(err)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <div class="view-full">
    <form class="auth-card" @submit.prevent="submit">
      <h1>登录 CotfeaOS</h1>
      <p class="sub">
        首次使用请在下方填写 server 地址；此后除登录外无需任何手工配置。
        每台 server 独立账号、独立登录。
      </p>
      <p v-if="props.notice" class="form-msg ok">{{ props.notice }}</p>

      <div class="field">
        <label for="login-server">Server 地址</label>
        <input
          id="login-server"
          v-model="address"
          type="text"
          spellcheck="false"
          autocomplete="off"
          placeholder="http://<host>:8081"
          :disabled="busy"
        />
      </div>
      <div class="field">
        <label for="login-user">用户名</label>
        <input
          id="login-user"
          v-model="username"
          type="text"
          autocomplete="username"
          placeholder="admin"
          :disabled="busy"
        />
      </div>
      <div class="field">
        <label for="login-pass">密码</label>
        <input
          id="login-pass"
          v-model="password"
          type="password"
          autocomplete="current-password"
          placeholder="密码"
          :disabled="busy"
        />
      </div>

      <button class="btn btn-primary btn-block" type="submit" :disabled="busy">
        {{ busy ? '正在连接…' : '登录' }}
      </button>
      <p v-if="message" class="form-msg" :class="ok ? 'ok' : 'error'">{{ message }}</p>
    </form>
  </div>
</template>
