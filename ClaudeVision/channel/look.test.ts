// Look and no resend (ticket #6), from the channel server's outside interface:
// a server started as Claude Code would start it, a phone on the WebSocket,
// and the look tool called over MCP. One server with the default setting, one
// with the fallback "send a Frame with every Utterance (never resend)".
import { afterAll, beforeAll, describe, expect, test } from 'bun:test'
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'

const TOKEN = 'look-test-token-0123456789'

type ChannelNote = { content: string; meta: Record<string, string> }
type Content = Array<{ type: string; text?: string; data?: string; mimeType?: string }>

type Server = {
  port: number
  client: Client
  notes: ChannelNote[]
  stateDir: string
}

function freePort(): number {
  const probe = Bun.serve({ port: 0, fetch: () => new Response() })
  const p = probe.port
  probe.stop(true)
  return p
}

async function until<T>(get: () => T | undefined, ms = 5_000): Promise<T> {
  const end = Date.now() + ms
  while (Date.now() < end) {
    const v = get()
    if (v !== undefined) return v
    await Bun.sleep(20)
  }
  throw new Error(`condition not met after ${ms}ms`)
}

async function startServer(extraEnv: Record<string, string>): Promise<Server> {
  const stateDir = mkdtempSync(join(tmpdir(), 'visionclaude-look-'))
  const port = freePort()
  const env: Record<string, string> = {}
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined) env[k] = v
  delete env.VISIONCLAUDE_FRAME_WITH_UTTERANCE
  Object.assign(env, {
    VISIONCLAUDE_PORT: String(port),
    VISIONCLAUDE_STATE_DIR: stateDir,
    VISIONCLAUDE_TOKEN: TOKEN,
    VISIONCLAUDE_NO_BROWSER: '1',
    VISIONCLAUDE_LOOK_WAIT_MS: '300',
    ELEVENLABS_API_KEY: '', // no paid calls
    ...extraEnv,
  })
  const notes: ChannelNote[] = []
  const client = new Client({ name: 'look-test', version: '0.0.0' })
  client.fallbackNotificationHandler = async n => {
    if (n.method === 'notifications/claude/channel') notes.push(n.params as unknown as ChannelNote)
  }
  await client.connect(
    new StdioClientTransport({
      command: process.execPath,
      args: [join(import.meta.dir, 'server.ts')],
      env,
      stderr: 'ignore',
    }),
  )
  const end = Date.now() + 10_000
  while (Date.now() < end) {
    try {
      if ((await fetch(`http://127.0.0.1:${port}/health`)).ok) break
    } catch {}
    await Bun.sleep(50)
  }
  return { port, client, notes, stateDir }
}

async function stopServer(s: Server | undefined) {
  if (!s) return
  await s.client.close()
  rmSync(s.stateDir, { recursive: true, force: true })
}

type Phone = { ws: WebSocket; messages: Array<Record<string, unknown>> }

async function openPhone(s: Server): Promise<Phone> {
  const ws = new WebSocket(`ws://127.0.0.1:${s.port}/ws?token=${TOKEN}`)
  const messages: Array<Record<string, unknown>> = []
  ws.addEventListener('message', ev => messages.push(JSON.parse(String(ev.data))))
  await new Promise<void>((resolve, reject) => {
    ws.onopen = () => resolve()
    ws.onclose = () => reject(new Error('websocket closed before open'))
  })
  await until(() => messages.find(m => m.status === 'connected'))
  return { ws, messages }
}

async function closePhone(p: Phone) {
  await new Promise<void>(resolve => {
    p.ws.onclose = () => resolve()
    p.ws.close()
  })
  await Bun.sleep(50) // the server drops it from its clients
}

/** A phone that answers each frame_request with `answer(detail)` (or ignores it if undefined). */
function answerFrameRequests(p: Phone, answer: (detail: string) => number[] | undefined, source = 'rayban') {
  p.ws.addEventListener('message', ev => {
    const m = JSON.parse(String(ev.data))
    if (m.type !== 'frame_request') return
    const bytes = answer(m.detail)
    if (!bytes) return
    p.ws.send(
      JSON.stringify({
        type: 'frame',
        request_id: m.id,
        detail: m.detail,
        source,
        image: Buffer.from(bytes).toString('base64'),
      }),
    )
  })
}

function b64(bytes: number[]): string {
  return Buffer.from(bytes).toString('base64')
}

async function utter(s: Server, p: Phone, id: string, text: string, image?: number[]): Promise<ChannelNote> {
  p.ws.send(JSON.stringify({ id, text, source: 'rayban', ...(image ? { image: b64(image) } : {}) }))
  return until(() => s.notes.find(n => n.meta.message_id === id))
}

async function look(s: Server, detail?: 'normal' | 'high'): Promise<Content> {
  const result = await s.client.callTool({ name: 'look', arguments: detail ? { detail } : {} })
  expect(result.isError).toBeFalsy()
  return result.content as Content
}

const FRAME_A = [0xff, 0xd8, 0xff, 0xa0, 1]
const FRAME_B = [0xff, 0xd8, 0xff, 0xb0, 2]
const FRAME_C = [0xff, 0xd8, 0xff, 0xc0, 3]
const FRAME_HIGH = [0xff, 0xd8, 0xff, 0xee, 4]
const FRAME_D = [0xff, 0xd8, 0xff, 0xd0, 5]

describe('default setting: Claude Looks when it needs to', () => {
  let s: Server
  beforeAll(async () => {
    s = await startServer({})
  })
  afterAll(() => stopServer(s))

  test('look before any Frame says there is none', async () => {
    const content = await look(s)
    expect(content.map(c => c.type)).toEqual(['text'])
    expect(content[0].text).toStartWith('No Frame yet')
  })

  test('an Utterance carries no Frame by default', async () => {
    const p = await openPhone(s)
    const n = await utter(s, p, 'u-1', 'what am I holding', FRAME_A)
    expect(n.content).toBe('what am I holding')
    expect(n.meta.file_path).toBeUndefined()
    await closePhone(p)
  })

  test('look returns the newest Frame as MCP image content', async () => {
    const p = await openPhone(s)
    await utter(s, p, 'u-2', 'and now', FRAME_B) // B is newer than A
    await closePhone(p)
    const content = await look(s)
    const image = content.find(c => c.type === 'image')!
    expect(image.mimeType).toBe('image/jpeg')
    expect([...Buffer.from(image.data!, 'base64')]).toEqual(FRAME_B)
    expect(content.find(c => c.type === 'text')!.text).toStartWith('Frame from rayban')
  })

  test('a second look with no new Frame does not resend it', async () => {
    const content = await look(s)
    expect(content.map(c => c.type)).toEqual(['text'])
    expect(content[0].text).toStartWith('No new Frame')
  })

  test('the same Frame sent again by the phone is still not resent', async () => {
    const p = await openPhone(s)
    await utter(s, p, 'u-3', 'still this', FRAME_B)
    await closePhone(p)
    const content = await look(s)
    expect(content.map(c => c.type)).toEqual(['text'])
    expect(content[0].text).toStartWith('No new Frame')
  })

  test('look asks the connected phone for a fresh Frame', async () => {
    const p = await openPhone(s)
    answerFrameRequests(p, () => FRAME_C)
    const content = await look(s)
    const req = p.messages.find(m => m.type === 'frame_request')!
    expect(req).toMatchObject({ type: 'frame_request', detail: 'normal' })
    expect(String(req.id)).toMatch(/^vc\d+-\d+$/)
    const image = content.find(c => c.type === 'image')!
    expect([...Buffer.from(image.data!, 'base64')]).toEqual(FRAME_C)

    // The phone answers the next request with the same Frame: not resent.
    const again = await look(s)
    expect(again.map(c => c.type)).toEqual(['text'])
    expect(again[0].text).toStartWith('No new Frame')
    await closePhone(p)
  })

  test('look with detail high returns the larger Frame the phone sends for it', async () => {
    const p = await openPhone(s)
    answerFrameRequests(p, detail => (detail === 'high' ? FRAME_HIGH : FRAME_C))
    const content = await look(s, 'high')
    expect(p.messages.find(m => m.type === 'frame_request')).toMatchObject({ detail: 'high' })
    const image = content.find(c => c.type === 'image')!
    expect([...Buffer.from(image.data!, 'base64')]).toEqual(FRAME_HIGH)
    await closePhone(p)
  })

  test('a phone that does not answer: look falls back to the newest Frame it has', async () => {
    const p = await openPhone(s)
    await utter(s, p, 'u-4', 'look at this', FRAME_A) // A was never looked at
    answerFrameRequests(p, () => undefined)
    const started = Date.now()
    const content = await look(s)
    expect(Date.now() - started).toBeGreaterThanOrEqual(250) // waited for the phone
    const image = content.find(c => c.type === 'image')!
    expect([...Buffer.from(image.data!, 'base64')]).toEqual(FRAME_A)
    await closePhone(p)
  })

  test('a phone with no Frame answers at once; look does not wait out the timer', async () => {
    const p = await openPhone(s)
    p.ws.addEventListener('message', ev => {
      const m = JSON.parse(String(ev.data))
      if (m.type === 'frame_request') p.ws.send(JSON.stringify({ type: 'frame', request_id: m.id, image: null }))
    })
    const started = Date.now()
    await look(s, 'high') // high waits 3x the 300 ms test wait
    expect(Date.now() - started).toBeLessThan(600)
    await closePhone(p)
  })

  test('bytes that are not an image are not kept as a Frame', async () => {
    const p = await openPhone(s)
    answerFrameRequests(p, () => [1, 2, 3, 4]) // not a JPEG/PNG/WebP/GIF
    const content = await look(s)
    expect(content.find(c => c.type === 'image')).toBeUndefined()
    expect(content[0].text).toStartWith('No new Frame') // the newest real Frame, already seen
    expect(content[0].text).toContain('Read ') // with its path, in case it left the context
    await closePhone(p)
  })

  test('a late answer, after look gave up, is ignored', async () => {
    const p = await openPhone(s)
    const late: string[] = []
    p.ws.addEventListener('message', ev => {
      const m = JSON.parse(String(ev.data))
      if (m.type === 'frame_request') late.push(m.id)
    })
    await look(s) // nobody answers: falls back, no new Frame
    p.ws.send(JSON.stringify({ type: 'frame', request_id: late[0], image: b64(FRAME_D) }))
    await Bun.sleep(100)
    await closePhone(p)
    const content = await look(s) // no phone now: the newest Frame is unchanged, D was dropped
    expect(content.find(c => c.type === 'image')).toBeUndefined()
  })

  test('a frame message from the phone is stored, never delivered as an Utterance', async () => {
    const before = s.notes.length
    const p = await openPhone(s)
    p.ws.send(JSON.stringify({ type: 'frame', id: 'f-1', text: 'ignored', image: b64([0xff, 0xd8, 0xff, 7]) }))
    await utter(s, p, 'u-5', 'after')
    expect(s.notes.slice(before).map(n => n.meta.message_id)).toEqual(['u-5'])
    await closePhone(p)
  })
})

describe('fallback setting: a Frame with every Utterance, never resent', () => {
  let s: Server
  beforeAll(async () => {
    s = await startServer({ VISIONCLAUDE_FRAME_WITH_UTTERANCE: '1' })
  })
  afterAll(() => stopServer(s))

  test('an Utterance carries the newest Frame', async () => {
    const p = await openPhone(s)
    const n = await utter(s, p, 'fb-1', 'what is this', FRAME_A)
    expect(n.content).toBe('what is this')
    expect(n.meta.file_path).toStartWith(join(s.stateDir, 'inbox'))
    expect([...readFileSync(n.meta.file_path)]).toEqual(FRAME_A)
    await closePhone(p)
  })

  test('the next Utterance with the same Frame does not carry it again', async () => {
    const p = await openPhone(s)
    const n = await utter(s, p, 'fb-2', 'and the price?', FRAME_A)
    expect(n.meta.file_path).toBeUndefined()
    const text = await utter(s, p, 'fb-3', 'no frame at all')
    expect(text.meta.file_path).toBeUndefined()
    await closePhone(p)
  })

  test('look does not resend the Frame the Utterance carried', async () => {
    const content = await look(s)
    expect(content.map(c => c.type)).toEqual(['text'])
    expect(content[0].text).toStartWith('No new Frame')
  })

  test('a new Frame is carried by the next Utterance', async () => {
    const p = await openPhone(s)
    const n = await utter(s, p, 'fb-4', 'and this one', FRAME_B)
    expect([...readFileSync(n.meta.file_path)]).toEqual(FRAME_B)
    await closePhone(p)
  })
})

describe('an inbox with an old picture', () => {
  let s: Server
  beforeAll(async () => {
    s = await startServer({}) // no inbox yet, so the start had nothing to clean
  })
  afterAll(() => stopServer(s))

  test('a new Frame makes the channel delete the pictures older than 7 days', async () => {
    const inbox = join(s.stateDir, 'inbox')
    mkdirSync(inbox)
    writeFileSync(join(inbox, 'frame-1700000000000-iphone.jpg'), 'from November 2023')
    const p = await openPhone(s)
    await utter(s, p, 'in-1', 'what is this', FRAME_A)
    expect(readdirSync(inbox).map(f => [...readFileSync(join(inbox, f))])).toEqual([FRAME_A])
    // Its own turn comes in 7 days: this is the kind of name that is deleted then.
    expect(readdirSync(inbox)[0]).toMatch(/^frame-\d{13}-rayban\.jpg$/)
    await closePhone(p)
  })
})
