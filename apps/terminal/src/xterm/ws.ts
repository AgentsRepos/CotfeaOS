/**
 * Terminal WebSocket transport (client side of the two-sided reference impl).
 *
 * Hard constraints (AC-19 / AC-20, ruling 20):
 *  - WS endpoint `/api/terminal/v1/ws` with NO query string and NO credential
 *    in the URL. No one-time credential, no `/session` endpoint.
 *  - The Bearer token is carried ONLY by the FIRST application frame after
 *    `open`: {type:'auth', token, serverId, cols, rows}. The server validates
 *    it before spawning a shell; on failure it closes the socket (code 1008)
 *    without creating a PTY and without any shell output or error frame.
 *  - Input / output / resize travel as JSON frames. `ready` echoes serverId
 *    (ignored: exactly one server this release). The server reports PTY
 *    failures with {type:'error',message}; an auth failure just closes the WS.
 *  - `close()` is the "close window -> kill PTY" signal: the server kills the
 *    whole PTY process group on WS close/error (and on ping/pong liveness
 *    timeout). The client has NO reconnect, NO idle timeout, NO fallback
 *    cleanup thread.
 *  - WS protocol-level ping/pong is answered by the browser automatically;
 *    there is no application-level keepalive frame here.
 */

export interface ConnectTerminalOptions {
  /** Normalized server origin (e.g. http://host:8081). */
  serverBaseUrl: string
  /** WS path, derived from manifest.backend + '/ws' (no query). */
  wsPath: string
  serverId: string
  /** Long-lived serverId-keyed Bearer token; used ONLY in the auth frame. */
  token: string
  cols: number
  rows: number
  onOutput: (data: string) => void
  onReady: () => void
  onClosed: (reason: string) => void
}

export interface TerminalConnection {
  sendInput(data: string): void
  sendResize(cols: number, rows: number): void
  /** Close the socket. Called from unmount(); never reconnects. */
  close(): void
}

interface ServerFrame {
  type?: string
  data?: string
  message?: string
  code?: number
  /** `ready` echoes the serverId back; ignored (one server this release). */
  serverId?: string | null
}

function buildWsUrl(serverBaseUrl: string, wsPath: string): string {
  const url = new URL(serverBaseUrl)
  url.protocol = url.protocol === 'https:' ? 'wss:' : 'ws:'
  url.pathname = wsPath
  // Explicitly clear any query / fragment: no credential may ever appear in the
  // WS URL. The token goes in the first frame, not here.
  url.search = ''
  url.hash = ''
  return url.toString()
}

function sendFrame(ws: WebSocket, frame: Record<string, unknown>): void {
  if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(frame))
}

export function connectTerminal(options: ConnectTerminalOptions): TerminalConnection {
  const url = buildWsUrl(options.serverBaseUrl, options.wsPath)
  // No subprotocol header, no query, no credential in the URL.
  const ws = new WebSocket(url)
  let closed = false

  function terminate(reason: string): void {
    if (closed) return
    closed = true
    try {
      ws.close()
    } catch {
      /* already closing */
    }
    options.onClosed(reason)
  }

  ws.onopen = () => {
    // MUST be the very first frame. The server does not spawn a shell until it
    // has validated this token; failure closes the WS with no PTY / no output.
    sendFrame(ws, {
      type: 'auth',
      token: options.token,
      serverId: options.serverId,
      cols: options.cols,
      rows: options.rows,
    })
  }

  ws.onmessage = (event: MessageEvent) => {
    if (typeof event.data !== 'string') return
    let frame: ServerFrame
    try {
      frame = JSON.parse(event.data) as ServerFrame
    } catch {
      return
    }
    switch (frame.type) {
      case 'ready':
        // serverId is echoed by the server; the client keeps credentials keyed
        // by its own serverId and ignores this field.
        options.onReady()
        break
      // The server closes the WS without any frame on an auth failure (AC-19),
      // and sends {type:'error'} when the PTY cannot be spawned. Both are
      // surfaced here; auth-error / exit stay tolerated for compatibility.
      case 'auth-error':
      case 'error':
        terminate(frame.message || '终端会话不可用')
        break
      case 'output':
        if (typeof frame.data === 'string') options.onOutput(frame.data)
        break
      case 'exit':
        terminate(
          typeof frame.code === 'number'
            ? `shell 已退出（code ${frame.code}）`
            : 'shell 已退出',
        )
        break
      default:
        break
    }
  }

  ws.onerror = () => terminate('终端连接出错')
  ws.onclose = (event: CloseEvent) => {
    if (closed) return
    // The server uses close codes instead of frames for auth/lifecycle
    // outcomes: 1008 auth / Origin rejected (no PTY, no shell output),
    // 1011 PTY unavailable, 1000 shell exited. Keep the message explicit.
    switch (event.code) {
      case 1008:
        terminate('终端认证失败或来源校验未通过，会话未创建')
        return
      case 1011:
        terminate('server 无法创建终端会话（PTY 不可用）')
        return
      case 1000:
        terminate('shell 已退出')
        return
      default:
        terminate('终端连接已关闭')
    }
  }

  return {
    sendInput(data: string): void {
      if (!closed) sendFrame(ws, { type: 'input', data })
    },
    sendResize(cols: number, rows: number): void {
      if (!closed) sendFrame(ws, { type: 'resize', cols, rows })
    },
    close(): void {
      if (closed) return
      closed = true
      // onclose is intentionally silent after an explicit close: the server
      // observes the WS close and immediately kills the PTY process group.
      try {
        ws.close()
      } catch {
        /* already closed */
      }
    },
  }
}
