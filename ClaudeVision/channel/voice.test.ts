// Seam 1 for the streamed Reply voice (spec #2, ticket #7). Starts server.ts
// like server.test.ts does, with ElevenLabs replaced by a local Bun stub
// (ELEVENLABS_BASE_URL): the real API is never called. The key starts empty
// and is set through POST /config/tts with a dummy value, as the phone does.
import { afterAll, beforeAll, beforeEach, expect, test } from 'bun:test'
import { mkdtempSync, rmSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'

const TOKEN = 'test-token-voice-0123456789ab'
const DUMMY_KEY = 'dummy-elevenlabs-key'
/** voice.ts' VOICE_GRACE_MS: how long a voice nobody listens to keeps streaming. */
const VOICE_GRACE_MS = 5_000
const VOICE_ID = 'voice-from-env-file'

// ── The ElevenLabs stub ─────────────────────────────────────────────────────

type StubCall = { voice: string; model: string; key: string | null; format: string | null; text: string }
/** Per-model behaviour: 'stream' sends a first chunk, then the rest on release(). */
type ModelBehaviour = 'stream' | 'fail' | 'hang'

const calls: StubCall[] = []
let behaviour: Record<string, ModelBehaviour> = {}
let release: () => void = () => {}
let stubFinished = false
const FIRST = new Uint8Array([0xff, 0xfb, 0x90, 0x64, 1, 2, 3, 4])
const REST = new Uint8Array([5, 6, 7, 8, 9])

const stub = Bun.serve({
  port: 0,
  async fetch(req) {
    const url = new URL(req.url)
    const m = url.pathname.match(/^\/v1\/text-to-speech\/([^/]+)\/stream$/)
    if (!m || req.method !== 'POST') return new Response('stub: not found', { status: 404 })
    const body = (await req.json()) as { text: string; model_id: string }
    calls.push({
      voice: decodeURIComponent(m[1]),
      model: body.model_id,
      key: req.headers.get('xi-api-key'),
      format: url.searchParams.get('output_format'),
      text: body.text,
    })
    const b = behaviour[body.model_id] ?? 'fail'
    if (b === 'fail') return Response.json({ detail: 'stub failure' }, { status: 400 })
    if (b === 'hang') {
      // Never answers; ends when the server aborts the request.
      await new Promise<void>(r => req.signal.addEventListener('abort', () => r()))
      return new Response('aborted', { status: 499 })
    }
    const released = new Promise<void>(r => (release = r))
    stubFinished = false
    return new Response(
      new ReadableStream<Uint8Array>({
        async start(c) {
          c.enqueue(FIRST)
          await released
          c.enqueue(REST)
          stubFinished = true
          c.close()
        },
      }),
      { headers: { 'content-type': 'audio/mpeg' } },
    )
  },
})

// ── The channel server ──────────────────────────────────────────────────────

let stateDir: string
let port: number
let client: Client

function freePort(): number {
  const probe = Bun.serve({ port: 0, fetch: () => new Response() })
  const p = probe.port
  probe.stop(true)
  return p
}

async function waitForHealth(url: string, ms = 10_000): Promise<void> {
  const end = Date.now() + ms
  while (Date.now() < end) {
    try {
      if ((await fetch(url)).ok) return
    } catch {}
    await Bun.sleep(50)
  }
  throw new Error(`server not healthy at ${url} after ${ms}ms`)
}

const base = (path: string) => `http://127.0.0.1:${port}${path}`
const auth = { authorization: `Bearer ${TOKEN}` }

beforeAll(async () => {
  stateDir = mkdtempSync(join(tmpdir(), 'visionclaude-voice-test-'))
  // The voice ID comes from the server's env file, not its environment.
  writeFileSync(join(stateDir, '.env'), `ELEVENLABS_VOICE_ID=${VOICE_ID}\n`)
  port = freePort()
  const env: Record<string, string> = {}
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined && !k.startsWith('ELEVENLABS_')) env[k] = v
  Object.assign(env, {
    VISIONCLAUDE_PORT: String(port),
    VISIONCLAUDE_STATE_DIR: stateDir,
    VISIONCLAUDE_TOKEN: TOKEN,
    VISIONCLAUDE_NO_BROWSER: '1',
    ELEVENLABS_API_KEY: '', // set below through /config/tts, with a dummy key
    ELEVENLABS_BASE_URL: `http://127.0.0.1:${stub.port}`,
  })
  client = new Client({ name: 'visionclaude-voice-test', version: '0.0.0' })
  await client.connect(
    new StdioClientTransport({
      command: process.execPath,
      args: [join(import.meta.dir, 'server.ts')],
      env,
      stderr: 'ignore',
    }),
  )
  await waitForHealth(base('/health'))
})

afterAll(async () => {
  await client?.close()
  stub.stop(true)
  rmSync(stateDir, { recursive: true, force: true })
})

beforeEach(() => {
  calls.length = 0
  behaviour = {}
})

/** Calls `reply` with a phone connected and returns the reply's audio_url. */
async function replyAudioUrl(text: string): Promise<string | undefined> {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?token=${TOKEN}`)
  const gotReply = new Promise<Record<string, unknown>>(resolve => {
    ws.onmessage = ev => {
      const m = JSON.parse(String(ev.data))
      if (m.type === 'reply' && m.text === text) resolve(m)
    }
  })
  await new Promise<void>((resolve, reject) => {
    ws.onopen = () => resolve()
    ws.onclose = () => reject(new Error('websocket closed before open'))
  })
  await client.callTool({ name: 'reply', arguments: { text } })
  const reply = await gotReply
  ws.close()
  return reply.audio_url as string | undefined
}

// ── Tests (in order: the key is off until /config/tts sets it) ──────────────

test('with no key, a reply carries no audio_url and health shows tts off', async () => {
  expect((await (await fetch(base('/health'))).json()).tts).toBe(false)
  expect(await replyAudioUrl('no key yet')).toBeUndefined()
  expect(calls).toHaveLength(0)
})

test('POST /config/tts with a dummy key turns tts on in /health', async () => {
  const res = await fetch(base('/config/tts'), {
    method: 'POST',
    headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ key: DUMMY_KEY }),
  })
  expect(res.status).toBe(200)
  expect(await res.json()).toEqual({ ok: true, applied: true })
  expect((await (await fetch(base('/health'))).json()).tts).toBe(true)
})

test('a reply sends the phone a /voice/ URL at once, without calling ElevenLabs', async () => {
  const url = await replyAudioUrl('just the url')
  expect(url).toMatch(/^\/voice\/[0-9a-f-]{36}$/)
  expect(calls).toHaveLength(0)
})

test('the voice route sends its first bytes before the stub has finished', async () => {
  behaviour = { eleven_v4_turbo: 'stream' }
  const url = await replyAudioUrl('stream me')
  const res = await fetch(base(url!), { headers: auth })
  expect(res.status).toBe(200)
  expect(res.headers.get('content-type')).toBe('audio/mpeg')
  expect(res.headers.get('x-voice-model')).toBe('eleven_v4_turbo')

  const reader = res.body!.getReader()
  const first = await reader.read()
  expect(stubFinished).toBe(false)
  expect(Array.from(first.value!)).toEqual(Array.from(FIRST))

  release()
  const rest: number[] = []
  for (let r = await reader.read(); !r.done; r = await reader.read()) rest.push(...r.value)
  expect(stubFinished).toBe(true)
  expect(rest).toEqual(Array.from(REST))

  expect(calls).toEqual([
    { voice: VOICE_ID, model: 'eleven_v4_turbo', key: DUMMY_KEY, format: 'mp3_44100_128', text: 'stream me' },
  ])
})

test('when the first model fails, the fallback model is used', async () => {
  behaviour = { eleven_v4_turbo: 'fail', eleven_flash_v2_5: 'stream' }
  const url = await replyAudioUrl('fall back once')
  const res = await fetch(base(url!), { headers: auth })
  expect(res.status).toBe(200)
  expect(res.headers.get('x-voice-model')).toBe('eleven_flash_v2_5')
  release()
  expect(new Uint8Array(await res.arrayBuffer())).toEqual(new Uint8Array([...FIRST, ...REST]))
  expect(calls.map(c => c.model)).toEqual(['eleven_v4_turbo', 'eleven_flash_v2_5'])
})

test('when every model fails, the route tells the phone to use its own voice', async () => {
  behaviour = { eleven_v4_turbo: 'fail', eleven_flash_v2_5: 'fail' }
  const url = await replyAudioUrl('fall back to the phone')
  const res = await fetch(base(url!), { headers: auth })
  expect(res.status).toBe(502)
  expect(await res.json()).toMatchObject({ fallback: 'device' })
  expect(calls.map(c => c.model)).toEqual(['eleven_v4_turbo', 'eleven_flash_v2_5'])
})

test('when the first model hangs, the fallback model still plays', async () => {
  behaviour = { eleven_v4_turbo: 'hang', eleven_flash_v2_5: 'stream' }
  const url = await replyAudioUrl('first model hangs')
  const t0 = Date.now()
  const res = await fetch(base(url!), { headers: auth })
  // Inside the phone's 10 s wait for first audio (StreamedVoicePlayer.startTimeout).
  expect(Date.now() - t0).toBeLessThan(8_000)
  expect(res.headers.get('x-voice-model')).toBe('eleven_flash_v2_5')
  release()
  await res.arrayBuffer()
  expect(calls.map(c => c.model)).toEqual(['eleven_v4_turbo', 'eleven_flash_v2_5'])
}, 15_000)

test('a phone that hangs up stops the server from trying the next model', async () => {
  behaviour = { eleven_v4_turbo: 'hang', eleven_flash_v2_5: 'stream' }
  const url = await replyAudioUrl('phone hangs up')
  const phone = new AbortController()
  const req = fetch(base(url!), { headers: auth, signal: phone.signal }).catch(() => undefined)
  while (calls.length === 0) await Bun.sleep(10)
  phone.abort()
  await req
  await Bun.sleep(5_000) // past the server's 4 s wait on the first model
  expect(calls.map(c => c.model)).toEqual(['eleven_v4_turbo'])
}, 15_000)

test('the voice route needs the token, and ElevenLabs is called once per reply', async () => {
  behaviour = { eleven_v4_turbo: 'stream' }
  const url = await replyAudioUrl('only once')
  expect((await fetch(base(url!))).status).toBe(401)
  expect(calls).toHaveLength(0)

  const res = await fetch(base(`${url}?token=${TOKEN}`))
  expect(res.status).toBe(200)
  release()
  await res.arrayBuffer()
  // Asking again replays the same audio: no second ElevenLabs call, no credits.
  const again = await fetch(base(url!), { headers: auth })
  expect(again.status).toBe(200)
  expect(new Uint8Array(await again.arrayBuffer())).toEqual(new Uint8Array([...FIRST, ...REST]))
  expect(calls).toHaveLength(1)
})

// Issue #51: AudioStreaming (the iOS player) first sends a `Range: bytes=0-1`
// probe, cancels it as soon as the headers arrive, then opens the real GET.
// The voice used to be one-use: the probe spent it (and cancelled ElevenLabs
// after a few characters), and the real GET got 404, a NetworkError.
test('a probe the phone cancels after the headers leaves the voice for the real request', async () => {
  behaviour = { eleven_v4_turbo: 'stream' }
  const url = await replyAudioUrl('probe first, then stream')
  const probe = new AbortController()
  const head = await fetch(base(url!), { headers: { ...auth, range: 'bytes=0-1' }, signal: probe.signal })
  expect(head.status).toBe(200)
  expect(head.headers.get('accept-ranges')).toBe('none')
  probe.abort()
  await Bun.sleep(100)

  const res = await fetch(base(url!), { headers: auth })
  expect(res.status).toBe(200)
  const reader = res.body!.getReader()
  const first = await reader.read()
  expect(Array.from(first.value!)).toEqual(Array.from(FIRST))
  release()
  const rest: number[] = []
  for (let r = await reader.read(); !r.done; r = await reader.read()) rest.push(...r.value)
  expect(rest).toEqual(Array.from(REST))
  expect(stubFinished).toBe(true)
  expect(calls).toHaveLength(1)
})

test('when every phone request is gone, ElevenLabs is cancelled after a short grace', async () => {
  behaviour = { eleven_v4_turbo: 'stream' }
  const url = await replyAudioUrl('nobody listens')
  const phone = new AbortController()
  const res = await fetch(base(url!), { headers: auth, signal: phone.signal })
  await res.body!.getReader().read()
  phone.abort()
  await Bun.sleep(VOICE_GRACE_MS + 1_000)
  release()
  await Bun.sleep(100)
  expect(stubFinished).toBe(false)
}, 15_000)

test('the voice route refuses unknown and malformed ids', async () => {
  expect((await fetch(base(`/voice/${crypto.randomUUID()}`), { headers: auth })).status).toBe(404)
  expect((await fetch(base('/voice/..%2Fsecret'), { headers: auth })).status).toBe(400)
  expect(calls).toHaveLength(0)
})
