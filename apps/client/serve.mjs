#!/usr/bin/env node
/**
 * CotfeaOS lightweight static server (:8080).
 *
 * Node built-in http ONLY. It serves the built SPA (and component bundles),
 * applies correct MIME types, SPA fallback, path-traversal protection and
 * security headers (including CSP). It contains NO business logic and
 * deliberately DOES NOT proxy /api/*: the browser calls the server API
 * cross-origin, and every /api/* request here is answered locally with 404.
 *
 * Env:
 *   COTFEA_CLIENT_ROOT      static root (default /usr/share/cotfea-client)
 *   COTFEA_CLIENT_PORT      listen port (default 8080); PORT is also honored
 *   COTFEA_CLIENT_HOST     listen host (default 0.0.0.0)
 *   COTFEA_SERVER_ORIGINS   optional comma-separated origins to tighten
 *                           connect-src (default: allow any http/https/ws/wss
 *                           so a user-entered server address needs 0 config)
 */
import http from 'node:http'
import fs from 'node:fs'
import fsp from 'node:fs/promises'
import path from 'node:path'

// Whoever runs `systemctl --user` owns this process. Root is refused so
// `sudo systemctl --user` cannot start the static server as root.
// Exit 78 matches RestartPreventExitStatus=78 on the user unit.
if (typeof process.getuid === 'function' && process.getuid() === 0) {
  process.stderr.write(
    '[cotfea-client] refusing to run as root. Start it with systemctl --user as a normal user.\n',
  )
  process.exit(78)
}
const nodeMajor = Number(process.versions.node.split('.')[0])
if (!Number.isInteger(nodeMajor) || nodeMajor < 18) {
  process.stderr.write(
    `[cotfea-client] Node.js ${process.versions.node} is older than 18. The account that runs systemctl --user must provide Node.js >= 18.\n`,
  )
  process.exit(78)
}

const ROOT = path.resolve(process.env.COTFEA_CLIENT_ROOT || '/usr/share/cotfea-client')
const PORT = Number.parseInt(
  process.env.COTFEA_CLIENT_PORT || process.env.PORT || '8080',
  10,
)
const HOST = process.env.COTFEA_CLIENT_HOST || '0.0.0.0'

const MIME = Object.freeze({
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.map': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
  '.wasm': 'application/wasm',
  '.txt': 'text/plain; charset=utf-8',
})

function buildCsp() {
  const configured = (process.env.COTFEA_SERVER_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)
  // The server address is entered by the user at runtime. Allowing schemes by
  // default keeps "0 manual config"; COTFEA_SERVER_ORIGINS narrows it in prod.
  const connectSources = configured.length
    ? configured.join(' ')
    : 'http: https: ws: wss:'
  return [
    "default-src 'self'",
    "script-src 'self'",                 // no inline scripts, no eval -> XSS mitigation
    "style-src 'self' 'unsafe-inline'", // window inline geometry + injected xterm CSS
    "img-src 'self' data:",
    "font-src 'self' data:",
    `connect-src 'self' ${connectSources}`,
    "worker-src 'self'",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ].join('; ')
}

const CSP = buildCsp()

function securityHeaders() {
  return {
    'Content-Security-Policy': CSP,
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'no-referrer',
    'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
    'Cache-Control': 'no-cache',
  }
}

function sendJson(res, status, body) {
  const payload = JSON.stringify(body)
  res.writeHead(status, {
    ...securityHeaders(),
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(payload),
  })
  res.end(payload)
}

function sendText(res, status, text) {
  res.writeHead(status, {
    ...securityHeaders(),
    'Content-Type': 'text/plain; charset=utf-8',
    'Content-Length': Buffer.byteLength(text),
  })
  res.end(text)
}

async function serveFile(req, res, filePath) {
  let stat
  try {
    stat = await fsp.stat(filePath)
  } catch {
    return false
  }
  if (!stat.isFile()) return false

  const ext = path.extname(filePath).toLowerCase()
  const headers = {
    ...securityHeaders(),
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Content-Length': stat.size,
  }
  if (req.method === 'HEAD') {
    res.writeHead(200, headers)
    res.end()
    return true
  }
  res.writeHead(200, headers)
  const stream = fs.createReadStream(filePath)
  stream.on('error', () => {
    if (!res.headersSent) res.writeHead(500, securityHeaders())
    res.end()
  })
  stream.pipe(res)
  return true
}

const server = http.createServer(async (req, res) => {
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.setHeader('Allow', 'GET, HEAD')
    sendText(res, 405, 'Method Not Allowed')
    return
  }

  let pathname
  try {
    pathname = decodeURIComponent(new URL(req.url || '/', 'http://localhost').pathname)
  } catch {
    sendText(res, 400, 'Bad Request')
    return
  }

  // ---- No API reverse proxy. This service is static-only by contract. ----
  // The browser talks to the server cross-origin with an Authorization header;
  // there is intentionally no forwarding / proxying of any kind in this file.
  if (pathname === '/api' || pathname.startsWith('/api/')) {
    sendJson(res, 404, {
      ok: false,
      error: {
        code: 'NOT_PROXIED',
        message: 'This static server does not proxy /api/*; call the server API directly.',
      },
    })
    return
  }

  // ---- Path traversal protection ----
  const relative = pathname.replace(/^\/+/, '')
  const resolved = path.resolve(ROOT, relative)
  if (resolved !== ROOT && !resolved.startsWith(ROOT + path.sep)) {
    sendText(res, 403, 'Forbidden')
    return
  }

  // A directory (or the root) resolves to index.html.
  const target = resolved === ROOT ? path.join(ROOT, 'index.html') : resolved
  if (await serveFile(req, res, target)) return

  // ---- SPA fallback (only for extension-less routes) ----
  if (!path.extname(pathname)) {
    if (await serveFile(req, res, path.join(ROOT, 'index.html'))) return
  }

  sendText(res, 404, 'Not Found')
})

server.on('clientError', (_err, socket) => {
  socket.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n')
})

// Startup line only: request URLs/headers are never logged, so no credential
// can ever appear in a log file.
server.listen(PORT, HOST, () => {
  console.log(`[cotfea-client] serving ${ROOT} on http://${HOST}:${PORT}`)
})
