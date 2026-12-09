// The phone's WebSocket: /ws upgrade, and the messages the phone sends on it.
import { mkdirSync, writeFileSync } from 'fs'
import { join } from 'path'
import type { WebSocketHandler } from 'bun'
import { checkAuth, unauthorized } from '../auth'
import { deliver, type Source } from '../channel'
import { INBOX_DIR } from '../config'
import { log } from '../log'
import { clients, nextId } from '../phones'
import { type Route, UPGRADED } from './route'

export const socketRoute: Route = (req, url, server) => {
  if (url.pathname !== '/ws') return null
  if (!checkAuth(req)) return unauthorized()
  if (server.upgrade(req)) return UPGRADED
  return new Response('upgrade failed', { status: 400 })
}

export const socketHandler: WebSocketHandler<undefined> = {
  open: ws => {
    clients.add(ws)
    log(`📱 client connected (${clients.size} total)`)
    ws.send(JSON.stringify({ type: 'status', status: 'connected' }))
  },
  close: ws => {
    clients.delete(ws)
    log(`📱 client disconnected (${clients.size} total)`)
  },
  message: (_, raw) => {
    try {
      const msg = JSON.parse(String(raw)) as {
        id?: string
        text?: string
        source?: string
        image?: string // base64
      }
      const id = msg.id ?? nextId()
      const source = (msg.source ?? 'iphone') as Source

      // If image is included as base64, save to disk
      let image: { path: string; name: string } | undefined
      if (msg.image) {
        mkdirSync(INBOX_DIR, { recursive: true })
        const buf = Buffer.from(msg.image, 'base64')
        const path = join(INBOX_DIR, `${Date.now()}-${source}.jpg`)
        writeFileSync(path, buf)
        image = { path, name: `${source}-frame.jpg` }
        log(`📷 saved ${source} frame via WS (${(buf.length / 1024).toFixed(0)}KB)`)
      }

      if (msg.text?.trim() || image) {
        deliver(id, msg.text?.trim() ?? '', source, image)
      }
    } catch (e) {
      log(`WS parse error: ${e}`)
    }
  },
}
