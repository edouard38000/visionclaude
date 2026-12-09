// The phone's WebSocket: /ws upgrade, and the messages the phone sends on it.
import type { WebSocketHandler } from 'bun'
import { checkAuth, unauthorized } from '../auth'
import { deliver, type Source } from '../channel'
import { answerWithoutFrame, storeFrame } from '../frames'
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
        type?: string // 'frame': a Frame only, often the answer to a frame_request
        request_id?: string
        detail?: string
        id?: string
        text?: string
        source?: string
        image?: string | null // base64; null in a frame answer means the phone has no Frame
      }
      const id = msg.id ?? nextId()
      const source = (msg.source ?? 'iphone') as Source

      // The image becomes the newest Frame (frames.ts); it is not delivered.
      if (msg.type === 'frame' && !msg.image && msg.request_id) answerWithoutFrame(msg.request_id)
      if (msg.image) {
        storeFrame(Buffer.from(msg.image, 'base64'), source, {
          detail: msg.detail === 'high' ? 'high' : 'normal',
          requestId: msg.request_id,
        })
      }

      if (msg.type !== 'frame' && msg.text?.trim()) {
        deliver(id, msg.text.trim(), source)
      }
    } catch (e) {
      log(`WS parse error: ${e}`)
    }
  },
}
