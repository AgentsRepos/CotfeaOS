<script setup lang="ts">
/**
 * First-run administrator creation for the currently selected server.
 * A fresh server has no users: every /api/* except the setup/read-only probes
 * is rejected, so this view is reached by the startup setup/status probe.
 */
import { onMounted, ref } from 'vue'
import {
  ApiError,
  createAdmin,
  describeError,
  getSetupStatus,
} from '../connection/api'
import { getActiveServerId, getBaseUrl } from '../connection/registry'

const emit = defineEmits<{
  (e: 'done', username: string): void
  (e: 'already'): void
}>()

const serverId = getActiveServerId() ?? ''
const baseUrl = serverId ? getBaseUrl(serverId) : null

const username = ref('')
const password = ref('')
const busy = ref(false)
const message = ref('')
const ok = ref(false)

onMounted(async () => {
  if (!serverId) {
    emit('already')
    return
  }
  try {
    // Guard against visiting /setup on an already-initialized server (AC-5).
    const status = await getSetupStatus(serverId)
    if (status.initialized) emit('already')
  } catch {
    // The probe failing must not block the form; submitting gives a clear error.
  }
})

async function submit(): Promise<void> {
  if (busy.value) return
  message.value = ''
  ok.value = false
  const name = username.value.trim()
  if (!name || !password.value) {
    message.value = '请填写用户名和密码'
    return
  }
  busy.value = true
  try {
    // setup/admin returns a token too, but the release flow is explicitly
    // setup -> login -> desktop: we ignore it and log in with the new account.
    await createAdmin(serverId, name, password.value)
    ok.value = true
    message.value = '管理员已创建，请登录'
    emit('done', name)
  } catch (err) {
    if (err instanceof ApiError && err.code === 'ALREADY_INITIALIZED') {
      emit('already')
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
      <h1>创建管理员</h1>
      <p class="sub">
        这是该 server 的首次初始化。管理员账号只保存在这台 server 自己的账号库中，
        与其他 server 完全独立。
      </p>
      <p v-if="baseUrl" class="server-line">目标 server：<b>{{ baseUrl }}</b></p>

      <div class="field">
        <label for="setup-user">用户名</label>
        <input
          id="setup-user"
          v-model="username"
          type="text"
          autocomplete="username"
          placeholder="admin"
          :disabled="busy"
        />
      </div>
      <div class="field">
        <label for="setup-pass">密码</label>
        <input
          id="setup-pass"
          v-model="password"
          type="password"
          autocomplete="new-password"
          placeholder="请设置一个足够强度的密码"
          :disabled="busy"
        />
      </div>

      <button class="btn btn-primary btn-block" type="submit" :disabled="busy">
        {{ busy ? '正在创建…' : '创建管理员并前往登录' }}
      </button>
      <p v-if="message" class="form-msg" :class="ok ? 'ok' : 'error'">{{ message }}</p>
    </form>
  </div>
</template>
