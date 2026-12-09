// The phones connected over WebSocket, and the messages sent to them.
// The WireOut shapes are the wire protocol the iOS app reads.
import type { ServerWebSocket } from 'bun'

export type WireOut =
  | { type: 'reply'; id: string; text: string; audio_url?: string }
  | { type: 'status'; status: string }
  | { type: 'thinking'; text: string }
  | { type: 'frame_request'; id: string; detail: 'normal' | 'high' } // look (ticket #6)

export const clients = new Set<ServerWebSocket<unknown>>()

let seq = 0
export function nextId() {
  return `vc${Date.now()}-${++seq}`
}

export function broadcast(m: WireOut) {
  const data = JSON.stringify(m)
  for (const ws of clients) if (ws.readyState === 1) ws.send(data)
}
