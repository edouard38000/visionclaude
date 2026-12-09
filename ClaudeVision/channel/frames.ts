// Frames (spec #2, ticket #6): the newest Frame from the phone, the fresh
// Frames the look tool asks the phone for, and which Frames Claude has seen.
// A Frame is known by the SHA-256 of its bytes, so the same picture sent twice
// is one Frame, and a Frame Claude has seen is never sent to it again.
import { createHash } from 'crypto'
import { mkdirSync, writeFileSync } from 'fs'
import { extname, join } from 'path'
import type { Source } from './channel'
import { INBOX_DIR } from './config'
import { log } from './log'
import { broadcast, clients, nextId } from './phones'

/** normal: the phone's usual Frame size. high: a larger Frame, for reading small text. */
export type Detail = 'normal' | 'high'

export type Frame = {
  path: string
  source: Source
  hash: string
  bytes: Buffer
  mimeType: string
  detail: Detail
  at: Date
}

/**
 * The fallback setting: when VISIONCLAUDE_FRAME_WITH_UTTERANCE=1 (env or the
 * state dir's .env), every Utterance carries the newest Frame, unless Claude
 * already saw it. Off by default: Claude calls look when it needs to see.
 */
export function frameWithUtterance(): boolean {
  return process.env.VISIONCLAUDE_FRAME_WITH_UTTERANCE === '1'
}

/** How long look waits for the phone to answer a frame request. */
function lookWaitMs(): number {
  const ms = Number(process.env.VISIONCLAUDE_LOOK_WAIT_MS)
  return Number.isFinite(ms) && ms >= 0 ? ms : 2_000
}

let newest: Frame | undefined
const seen = new Set<string>()
const SEEN_MAX = 1_000
const pending = new Map<string, (f: Frame) => void>()

function mimeFor(ext: string): string {
  const m: Record<string, string> = { '.png': 'image/png', '.webp': 'image/webp', '.gif': 'image/gif' }
  return m[ext] ?? 'image/jpeg'
}

/**
 * Keeps a Frame the phone sent: with an Utterance, on its own, or as the
 * answer to a frame request (`requestId`). Normal Frames become the newest
 * Frame; a high-detail Frame only answers the request that asked for it.
 * The same bytes as the newest Frame are the same Frame: nothing is written.
 */
export function storeFrame(
  bytes: Buffer,
  source: Source,
  opts: { ext?: string; detail?: Detail; requestId?: string } = {},
): Frame {
  const detail = opts.detail ?? 'normal'
  const hash = createHash('sha256').update(bytes).digest('hex')
  let frame: Frame
  if (newest && newest.hash === hash) {
    frame = newest
  } else {
    const ext = (opts.ext || '.jpg').toLowerCase()
    mkdirSync(INBOX_DIR, { recursive: true })
    const path = join(INBOX_DIR, `${Date.now()}-${source}${detail === 'high' ? '-high' : ''}${ext}`)
    writeFileSync(path, bytes)
    frame = { path, source, hash, bytes, mimeType: mimeFor(ext), detail, at: new Date() }
    if (detail === 'normal') newest = frame
    log(`📷 ${source} Frame${detail === 'high' ? ' (high detail)' : ''}: ${path} (${(bytes.length / 1024).toFixed(0)}KB)`)
  }
  if (opts.requestId) {
    pending.get(opts.requestId)?.(frame)
    pending.delete(opts.requestId)
  }
  return frame
}

/** Stores a Frame from a file the phone uploaded; keeps its extension. */
export async function storeUploadedFrame(f: File, source: Source): Promise<Frame> {
  return storeFrame(Buffer.from(await f.arrayBuffer()), source, { ext: extname(f.name) || '.jpg' })
}

export function newestFrame(): Frame | undefined {
  return newest
}

export function wasSeen(f: Frame): boolean {
  return seen.has(f.hash)
}

export function markSeen(f: Frame): void {
  seen.add(f.hash)
  if (seen.size > SEEN_MAX) seen.delete(seen.values().next().value as string)
}

/** The newest Frame if Claude hasn't seen it, marked seen; else undefined. */
export function takeUnseenNewest(): Frame | undefined {
  if (!newest || wasSeen(newest)) return undefined
  markSeen(newest)
  return newest
}

/**
 * Asks the connected phones for a fresh Frame (`frame_request` on the
 * WebSocket) and waits for the first answer, or undefined when no phone is
 * connected or none answers in time. Pattern from evalstate/mcp-webcam (MIT):
 * the tool pushes a capture request to the client and awaits its image.
 */
export function requestFrame(detail: Detail): Promise<Frame | undefined> {
  const open = [...clients].some(ws => ws.readyState === 1)
  if (!open) return Promise.resolve(undefined)
  const id = nextId()
  return new Promise(resolve => {
    const timer = setTimeout(() => {
      pending.delete(id)
      resolve(undefined)
    }, lookWaitMs())
    pending.set(id, f => {
      clearTimeout(timer)
      resolve(f)
    })
    broadcast({ type: 'frame_request', id, detail })
  })
}
