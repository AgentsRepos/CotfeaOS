<script setup lang="ts">
/**
 * xterm.js terminal window (client side).
 *
 * - Opens one WebSocket per window instance to `<backend>/ws`.
 * - Authenticates with a FIRST-FRAME message carrying the serverId-keyed Bearer
 *   token; the URL/query contain no credential at all.
 * - Input / output / resize travel as WS frames.
 * - `unmount()` -> dispose() -> conn.close(): closing the window kills the PTY
 *   on the server. There is no reconnect, idle timeout or cleanup thread.
 * - The component only READS ctx.window (state / onStateChange) to re-fit after
 *   maximize / Dock restore. It never manages stacking, focus, geometry or z.
 *
 * Styles are injected as a string (xterm CSS is imported with `?inline`) so the
 * library build emits exactly ONE self-contained ESM file: no separate CSS file
 * would ever be fetched by the client at runtime.
 */
import { nextTick, onBeforeUnmount, onMounted, ref } from 'vue'
import { Terminal } from '@xterm/xterm'
import { FitAddon } from '@xterm/addon-fit'
import xtermCss from '@xterm/xterm/css/xterm.css?inline'
import manifest from '../manifest.json'
import type { ComponentContext } from './index'
import { connectTerminal, type TerminalConnection } from './xterm/ws'

const props = defineProps<{ ctx: ComponentContext }>()

const host = ref<HTMLElement | null>(null)
const status = ref('正在连接终端…')

const COMPONENT_CSS = `
.cotfea-term-root{position:relative;width:100%;height:100%;overflow:hidden;background:#070c16}
.cotfea-term-view{width:100%;height:100%}
.cotfea-term-status{position:absolute;inset:0;display:grid;place-items:center;padding:20px;
  color:#9aa8c4;font-size:13px;text-align:center;line-height:1.7;pointer-events:none}
`

function injectCss(): void {
  if (document.getElementById('cotfea-terminal-css')) return
  const style = document.createElement('style')
  style.id = 'cotfea-terminal-css'
  style.textContent = `${xtermCss}\n${COMPONENT_CSS}`
  document.head.appendChild(style)
}

let term: Terminal | null = null
let fit: FitAddon | null = null
let conn: TerminalConnection | null = null
let observer: ResizeObserver | null = null
let stopStateListener: (() => void) | null = null
let disposed = false

function fitAndResize(): void {
  if (disposed || !term || !fit) return
  // A minimized window is hidden via v-show: its size is 0 and must be left
  // alone. After Dock restore / maximize we re-fit and notify the PTY.
  const state = props.ctx.window.state
  if (state === 'minimized' || state === 'closed') return
  try {
    fit.fit()
    conn?.sendResize(term.cols, term.rows)
  } catch {
    /* zero-size container during a transition; the next resize event fixes it */
  }
}

function dispose(): void {
  if (disposed) return
  disposed = true
  stopStateListener?.()
  stopStateListener = null
  observer?.disconnect()
  observer = null
  // Window closed -> close WS -> server immediately kills the PTY process
  // group. Minimizing never reaches here (v-show keeps this component alive).
  conn?.close()
  conn = null
  try {
    term?.dispose()
  } catch {
    /* ignore teardown errors */
  }
  term = null
  fit = null
}

onMounted(() => {
  injectCss()
  if (!host.value) return

  term = new Terminal({
    cursorBlink: true,
    convertEol: true,
    fontSize: 13,
    fontFamily: '"DejaVu Sans Mono", "Cascadia Mono", Menlo, Consolas, monospace',
    scrollback: 2000,
    theme: {
      background: '#070c16',
      foreground: '#e8eefc',
      cursor: '#4c9ffe',
      selectionBackground: 'rgba(76,159,254,0.35)',
    },
  })
  fit = new FitAddon()
  term.loadAddon(fit)
  term.open(host.value)
  fit.fit()

  const token = props.ctx.getToken()
  if (!token) {
    // No credential -> no WS at all. The framework guard should have prevented
    // this, but never attempt an unauthenticated terminal session.
    status.value = '缺少登录凭证，请重新登录'
    return
  }

  const wsPath = `${(manifest as { backend: string }).backend}/ws`
  conn = connectTerminal({
    serverBaseUrl: props.ctx.serverBaseUrl,
    wsPath,
    serverId: props.ctx.serverId,
    token,
    cols: term.cols,
    rows: term.rows,
    onOutput: (data) => term?.write(data),
    onReady: () => {
      status.value = ''
      fitAndResize()
    },
    onClosed: (reason) => {
      status.value = reason
      term?.write(`\r\n[${reason}]\r\n`)
    },
  })

  term.onData((data) => conn?.sendInput(data))
  term.onResize(({ cols, rows }) => conn?.sendResize(cols, rows))

  // Read-only use of ctx.window: re-fit after maximize / restore / Dock restore.
  // No stacking, focus, z-index or position logic lives in this component.
  stopStateListener = props.ctx.window.onStateChange((state) => {
    if (state === 'minimized' || state === 'closed') return
    void nextTick(() => requestAnimationFrame(fitAndResize))
  })

  observer = new ResizeObserver(() => fitAndResize())
  observer.observe(host.value)
})

onBeforeUnmount(dispose)
</script>

<template>
  <div class="cotfea-term-root">
    <div ref="host" class="cotfea-term-view"></div>
    <div v-if="status" class="cotfea-term-status">{{ status }}</div>
  </div>
</template>
