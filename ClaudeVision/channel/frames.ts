// Frames (spec #2, ticket #6): the newest Frame from the phone, the fresh
// Frames the look tool asks the phone for, and which Frames Claude has seen.
// A Frame is known by the SHA-256 of its bytes, so the same picture sent twice
// is one Frame, and a Frame Claude has seen is never sent to it again.
import { createHash } from 'crypto'
import { mkdirSync, writeFileSync } from 'fs'
import { join } from 'path'
import type { Source } from './channel'
import { INBOX_DIR } from './config'
import { deleteOldPictures } from './inbox'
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

/**
 * How long look waits for the phone to answer a frame request. A high-detail
 * Frame is larger and slower to encode and upload, so it gets three times as long.
 */
function lookWaitMs(detail: Detail): number {
  const raw = process.env.VISIONCLAUDE_LOOK_WAIT_MS
  const ms = raw ? Number(raw) : NaN
  const base = Number.isFinite(ms) && ms >= 0 ? ms : 2_000
  return detail === 'high' ? base * 3 : base
}

let newest: Frame | undefined
const seen = new Set<string>()
const SEEN_MAX = 1_000
const pending = new Map<string, (f: Frame | undefined) => void>()

/** The image type from the bytes themselves; undefined if not JPEG, PNG, WebP or GIF. */
function sniff(b: Buffer): { mimeType: string; ext: string } | undefined {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { mimeType: 'image/jpeg', ext: '.jpg' }
  if (b.length >= 8 && b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])))
    return { mimeType: 'image/png', ext: '.png' }
  if (b.length >= 12 && b.toString('latin1', 0, 4) === 'RIFF' && b.toString('latin1', 8, 12) === 'WEBP')
    return { mimeType: 'image/webp', ext: '.webp' }
  if (b.length >= 6 && /^GIF8[79]a$/.test(b.toString('latin1', 0, 6))) return { mimeType: 'image/gif', ext: '.gif' }
  return undefined
}

/** Only the two known sources name files; anything else is the phone camera. */
function safeSource(s: string): Source {
  return s === 'rayban' ? 'rayban' : 'iphone'
}

/** Answers a frame request with no Frame (the phone has none yet). */
export function answerWithoutFrame(requestId: string): void {
  pending.get(requestId)?.(undefined)
  pending.delete(requestId)
}

/**
 * Keeps a Frame the phone sent: with an Utterance, on its own, or as the
 * answer to a frame request (`requestId`). Normal Frames become the newest
 * Frame; a high-detail Frame only answers the request that asked for it.
 * The same bytes as the newest Frame are the same Frame: nothing is written.
 * Returns undefined, keeping nothing, for bytes that are not an image, and for
 * an answer to a request that is no longer waiting (late, or another phone's).
 */
export function storeFrame(
  bytes: Buffer,
  rawSource: string,
  opts: { detail?: Detail; requestId?: string } = {},
): Frame | undefined {
  const kind = sniff(bytes)
  if (!kind) {
    log(`📷 ignored a Frame that is not a JPEG, PNG, WebP or GIF (${bytes.length} bytes)`)
    return undefined
  }
  if (opts.requestId && !pending.has(opts.requestId)) return undefined
  const source = safeSource(rawSource)
  const detail = opts.detail ?? 'normal'
  const hash = createHash('sha256').update(bytes).digest('hex')
  let frame: Frame
  if (newest && newest.hash === hash) {
    frame = newest
  } else {
    mkdirSync(INBOX_DIR, { recursive: true })
    // inbox.ts deletes files with this kind of name after 7 days.
    const path = join(INBOX_DIR, `frame-${Date.now()}-${source}${detail === 'high' ? '-high' : ''}${kind.ext}`)
    writeFileSync(path, bytes)
    deleteOldPictures(INBOX_DIR)
    frame = { path, source, hash, bytes, mimeType: kind.mimeType, detail, at: new Date() }
    if (detail === 'normal') newest = frame
    log(`📷 ${source} Frame${detail === 'high' ? ' (high detail)' : ''}: ${path} (${(bytes.length / 1024).toFixed(0)}KB)`)
  }
  if (opts.requestId) {
    pending.get(opts.requestId)?.(frame)
    pending.delete(opts.requestId)
  }
  return frame
}

/** Stores a Frame from a file the phone uploaded. */
export async function storeUploadedFrame(f: File, source: string): Promise<Frame | undefined> {
  return storeFrame(Buffer.from(await f.arrayBuffer()), source)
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
 * connected, none answers in time, or the phone answers that it has none. Pattern from evalstate/mcp-webcam (MIT):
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
    }, lookWaitMs(detail))
    pending.set(id, f => {
      clearTimeout(timer)
      resolve(f)
    })
    broadcast({ type: 'frame_request', id, detail })
  })
}
