// Seam 1: the channel server's outside interface (spec #2, ticket #3).
// Starts server.ts as Claude Code would (MCP over stdio), on a free port with a
// temp state dir, and talks to it only from outside: HTTP, WebSocket, MCP tools.
import { afterAll, beforeAll, expect, test } from 'bun:test'
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'fs'
import { networkInterfaces, tmpdir } from 'os'
import { join } from 'path'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'

const TOKEN = 'test-token-0123456789abcdef'
/** Pictures an earlier run left in the inbox: two from November 2023, one from today. */
const OLD_PICTURE = 'frame-1700000000000-rayban.png'
const RECENT_PICTURE = `frame-${Date.now()}-rayban.png`
/** Named by a version that did not delete pictures yet. */
const PICTURE_FROM_BEFORE = '1700000000000-rayban.png'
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

beforeAll(async () => {
  stateDir = mkdtempSync(join(tmpdir(), 'visionclaude-test-'))
  mkdirSync(join(stateDir, 'inbox'))
  for (const name of [OLD_PICTURE, RECENT_PICTURE, PICTURE_FROM_BEFORE]) {
    writeFileSync(join(stateDir, 'inbox', name), 'picture')
  }
  port = freePort()
  const env: Record<string, string> = {}
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined) env[k] = v
  Object.assign(env, {
    VISIONCLAUDE_PORT: String(port),
    VISIONCLAUDE_STATE_DIR: stateDir,
    VISIONCLAUDE_TOKEN: TOKEN,
    VISIONCLAUDE_NO_BROWSER: '1',
    ELEVENLABS_API_KEY: '', // no paid calls: TTS stays off
    // Onboarding (#35): no real Ollama, no real server/.env
    OLLAMA_HOST_URL: 'http://127.0.0.1:9',
    ONBOARDING_ENV_FILE: join(stateDir, 'server.env'),
  })
  client = new Client({ name: 'visionclaude-test', version: '0.0.0' })
  client.fallbackNotificationHandler = async n => {
    if (n.method !== 'notifications/claude/channel') return
    const note = n.params as unknown as ChannelNote
    seenNotes.push(note)
    waiters.get(note.meta.message_id)?.(note)
    waiters.delete(note.meta.message_id)
  }
  await client.connect(
    new StdioClientTransport({
      command: process.execPath,
      args: [join(import.meta.dir, 'server.ts')],
      env,
      stderr: 'ignore',
    }),
  )
  await waitForHealth(`http://127.0.0.1:${port}/health`)
})

afterAll(async () => {
  await client?.close()
  rmSync(stateDir, { recursive: true, force: true })
})

test('health route answers ok without a token', async () => {
  const res = await fetch(`http://127.0.0.1:${port}/health`)
  expect(res.status).toBe(200)
  const body = await res.json()
  expect(body).toMatchObject({ status: 'ok', mode: 'channel', tts: false, auth: 'required' })
})

test('reply tool reaches a connected phone over WebSocket', async () => {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?token=${TOKEN}`)
  const messages: Array<Record<string, unknown>> = []
  const gotReply = new Promise<Record<string, unknown>>((resolve, reject) => {
    ws.onmessage = ev => {
      const m = JSON.parse(String(ev.data))
      messages.push(m)
      if (m.type === 'reply') resolve(m)
    }
    ws.onerror = () => reject(new Error('websocket error'))
  })
  await new Promise<void>((resolve, reject) => {
    ws.onopen = () => resolve()
    ws.onclose = () => reject(new Error('websocket closed before open'))
  })

  const result = await client.callTool({ name: 'reply', arguments: { text: 'hello from the test' } })
  expect(result.isError).toBeFalsy()
  const content = result.content as Array<{ type: string; text: string }>
  expect(content[0].text).toMatch(/^sent vc\d+-\d+$/)

  const reply = await gotReply
  expect(reply.text).toBe('hello from the test')
  expect(reply.audio_url).toBeUndefined()
  expect(messages[0]).toEqual({ type: 'status', status: 'connected' })
  ws.close()
})

// ── Helpers for the tests below ─────────────────────────────────────────────

type ChannelNote = { content: string; meta: Record<string, string> }

/** Waits for the channel notification whose message_id is `id`. */
function nextChannelNote(id: string, ms = 5_000): Promise<ChannelNote> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      waiters.delete(id)
      reject(new Error(`no channel notification for ${id} after ${ms}ms`))
    }, ms)
    waiters.set(id, note => {
      clearTimeout(timer)
      resolve(note)
    })
  })
}
const waiters = new Map<string, (n: ChannelNote) => void>()
const seenNotes: ChannelNote[] = []

function base(path: string): string {
  return `http://127.0.0.1:${port}${path}`
}
const auth = { authorization: `Bearer ${TOKEN}` }

async function openPhone(): Promise<{ ws: WebSocket; messages: Array<Record<string, unknown>> }> {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?token=${TOKEN}`)
  const messages: Array<Record<string, unknown>> = []
  ws.onmessage = ev => messages.push(JSON.parse(String(ev.data)))
  await new Promise<void>((resolve, reject) => {
    ws.onopen = () => resolve()
    ws.onclose = () => reject(new Error('websocket closed before open'))
  })
  return { ws, messages }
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

const PNG = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 9, 9]

function inboxFiles(): string[] {
  try {
    return readdirSync(join(stateDir, 'inbox'))
  } catch {
    return []
  }
}

// ── MCP tools ───────────────────────────────────────────────────────────────

test('lists the reply, edit_message and look tools', async () => {
  const { tools } = await client.listTools()
  expect(tools.map(t => t.name).sort()).toEqual(['edit_message', 'look', 'reply'])
  const reply = tools.find(t => t.name === 'reply')!
  // No option for files: the phone can't receive one.
  expect(Object.keys(reply.inputSchema.properties ?? {}).sort()).toEqual(['reply_to', 'text'])
  expect(reply.inputSchema.required).toEqual(['text'])
})

test('a tool call that fails is reported as an error', async () => {
  const result = await client.callTool({ name: 'reply', arguments: {} }) // no text
  expect(result.isError).toBe(true)
  const content = result.content as Array<{ type: string; text: string }>
  expect(content[0].text).toStartWith('reply: ')
})

test('edit_message tool re-sends a reply with the given id', async () => {
  const { ws, messages } = await openPhone()
  const result = await client.callTool({ name: 'edit_message', arguments: { message_id: 'vc1-1', text: 'edited' } })
  expect((result.content as Array<{ text: string }>)[0].text).toBe('ok')
  const m = await until(() => messages.find(x => x.type === 'reply'))
  expect(m).toEqual({ type: 'reply', id: 'vc1-1', text: 'edited' })
  ws.close()
})

test('unknown tool is an error', async () => {
  const result = await client.callTool({ name: 'nope', arguments: {} })
  expect(result.isError).toBe(true)
  expect((result.content as Array<{ text: string }>)[0].text).toBe('unknown: nope')
})

test('a reply reaches every connected phone and is logged as activity', async () => {
  const a = await openPhone()
  const b = await openPhone()
  await client.callTool({ name: 'reply', arguments: { text: 'to all phones' } })
  for (const p of [a, b]) {
    const m = await until(() => p.messages.find(x => x.type === 'reply'))
    expect(m.text).toBe('to all phones')
    expect(String(m.id)).toMatch(/^vc\d+-\d+$/)
  }
  a.ws.close()
  b.ws.close()
  const res = await fetch(base('/activity'), { headers: auth })
  const { activity } = (await res.json()) as { activity: Array<Record<string, unknown>> }
  expect(activity[0]).toMatchObject({ direction: 'out', source: 'claude', text: 'to all phones' })
})

// ── /upload ─────────────────────────────────────────────────────────────────

test('at its start the channel deletes the pictures older than 7 days, and none from before this version', () => {
  expect(inboxFiles()).toContain(PICTURE_FROM_BEFORE)
  expect(inboxFiles()).toContain(RECENT_PICTURE)
  expect(inboxFiles()).not.toContain(OLD_PICTURE)
})

test('upload refuses without the token', async () => {
  const form = new FormData()
  form.set('text', 'x')
  const res = await fetch(base('/upload'), { method: 'POST', body: form })
  expect(res.status).toBe(401)
  expect(await res.json()).toMatchObject({ error: 'unauthorized' })
})

test('upload with an image saves the Frame and delivers the text without it', async () => {
  const form = new FormData()
  form.set('id', 'up-1')
  form.set('text', 'what is this')
  form.set('source', 'rayban')
  form.set('image', new File([new Uint8Array([0xff, 0xd8, 0xff, 1, 2, 3])], 'frame.jpg', { type: 'image/jpeg' }))
  const note = nextChannelNote('up-1')
  const res = await fetch(base('/upload'), { method: 'POST', body: form, headers: auth })
  expect(res.status).toBe(204)
  const n = await note
  expect(n.content).toBe('what is this')
  expect(n.meta).toMatchObject({ chat_id: 'rayban', message_id: 'up-1', user: 'phone', source: 'rayban' })
  expect(n.meta.file_path).toBeUndefined() // Utterances carry no Frame by default (ticket #6)
  const saved = inboxFiles().filter(f => f.endsWith('-rayban.jpg'))
  expect(saved.map(f => [...readFileSync(join(stateDir, 'inbox', f))])).toContainEqual([0xff, 0xd8, 0xff, 1, 2, 3])
})

test('upload accepts the file field and the token as a query parameter; an image alone is a Frame only', async () => {
  const before = seenNotes.length
  const form = new FormData()
  form.set('id', 'up-2')
  form.set('file', new File([new Uint8Array(PNG)], 'pic.png', { type: 'image/png' }))
  const res = await fetch(base(`/upload?token=${TOKEN}`), { method: 'POST', body: form })
  expect(res.status).toBe(204)
  const saved = await until(() => inboxFiles().find(f => f.endsWith('-iphone.png')))
  expect([...readFileSync(join(stateDir, 'inbox', saved))]).toEqual(PNG)
  await Bun.sleep(200)
  expect(seenNotes.slice(before).map(x => x.meta.message_id)).not.toContain('up-2')
})

test('upload without an image delivers text only', async () => {
  const form = new FormData()
  form.set('id', 'up-3')
  form.set('text', 'just words')
  const note = nextChannelNote('up-3')
  const res = await fetch(base('/upload'), { method: 'POST', body: form, headers: auth })
  expect(res.status).toBe(204)
  const n = await note
  expect(n.content).toBe('just words')
  expect(n.meta.file_path).toBeUndefined()
})

// ── /message ────────────────────────────────────────────────────────────────

test('message refuses without the token', async () => {
  const res = await fetch(base('/message'), { method: 'POST', body: JSON.stringify({ text: 'x' }) })
  expect(res.status).toBe(401)
})

test('message delivers text to Claude and logs it', async () => {
  const note = nextChannelNote('msg-1')
  const res = await fetch(base('/message'), {
    method: 'POST',
    headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ id: 'msg-1', text: 'hello claude', source: 'rayban' }),
  })
  expect(res.status).toBe(200)
  expect(await res.json()).toEqual({ ok: true, id: 'msg-1', delivered_to: 0, clients: 0 })
  const n = await note
  expect(n.content).toBe('hello claude')
  expect(n.meta).toMatchObject({ chat_id: 'rayban', message_id: 'msg-1', source: 'rayban' })
  expect(typeof n.meta.ts).toBe('string')

  const act = await fetch(base('/activity'), { headers: auth })
  const { activity } = (await act.json()) as { activity: Array<Record<string, unknown>> }
  expect(activity[0]).toMatchObject({ direction: 'in', source: 'rayban', text: 'hello claude' })
})

test('message without an id gets one; empty text is sent as (empty)', async () => {
  const before = seenNotes.length
  const res = await fetch(base('/message'), {
    method: 'POST',
    headers: auth,
    body: JSON.stringify({}),
  })
  const body = (await res.json()) as { id: string }
  expect(body.id).toMatch(/^vc\d+-\d+$/)
  const n = await until(() => seenNotes.slice(before).find(x => x.meta.message_id === body.id))
  expect(n.content).toBe('(empty)')
  expect(n.meta.source).toBe('iphone')
})

// ── /files/ ─────────────────────────────────────────────────────────────────

test('files serves outbox files with their content type', async () => {
  mkdirSync(join(stateDir, 'outbox'), { recursive: true })
  writeFileSync(join(stateDir, 'outbox', 'sample.mp3'), 'ID3fake')
  const res = await fetch(base('/files/sample.mp3'), { headers: auth })
  expect(res.status).toBe(200)
  expect(res.headers.get('content-type')).toBe('audio/mpeg')
  expect(res.headers.get('access-control-allow-origin')).toBe('*')
  expect(await res.text()).toBe('ID3fake')

  writeFileSync(join(stateDir, 'outbox', 'blob.xyz'), 'b')
  const other = await fetch(base('/files/blob.xyz'), { headers: auth })
  expect(other.headers.get('content-type')).toBe('application/octet-stream')
})

test('files refuses without the token and serves with it', async () => {
  mkdirSync(join(stateDir, 'outbox'), { recursive: true })
  writeFileSync(join(stateDir, 'outbox', 'secret.mp3'), 'ID3private')

  const bare = await fetch(base('/files/secret.mp3'))
  expect(bare.status).toBe(401)
  expect(await bare.text()).not.toContain('ID3private')
  expect((await fetch(base('/files/secret.mp3?token=wrong'))).status).toBe(401)
  expect((await fetch(base('/files/missing.mp3'))).status).toBe(401) // no 404 oracle either
  expect(
    (await fetch(base('/files/secret.mp3'), { headers: { authorization: 'Bearer wrong' } })).status,
  ).toBe(401)

  const header = await fetch(base('/files/secret.mp3'), { headers: auth })
  expect(header.status).toBe(200)
  expect(await header.text()).toBe('ID3private')

  // The app's audio player loads a plain URL, so the token also works as ?token=.
  const query = await fetch(base(`/files/secret.mp3?token=${TOKEN}`))
  expect(query.status).toBe(200)
  expect(await query.text()).toBe('ID3private')
})

test('files answers 404 for a missing file and 400 for a path escape', async () => {
  expect((await fetch(base('/files/missing.mp3'), { headers: auth })).status).toBe(404)
  expect((await fetch(base('/files/..%2Fsecret'), { headers: auth })).status).toBe(400)
  expect((await fetch(base('/files/a..b'), { headers: auth })).status).toBe(400)
})

// ── /token, /local-ip, /activity, /config/tts, /send-sms, CORS, root ────────

test('token is given to localhost and refused to other hosts', async () => {
  const res = await fetch(base('/token'))
  expect(res.status).toBe(200)
  expect(await res.json()).toEqual({ token: TOKEN })
  const viaLocalhost = await fetch(`http://localhost:${port}/token`)
  expect(viaLocalhost.status).toBe(200)
  expect(await viaLocalhost.json()).toEqual({ token: TOKEN })
  const bareLocalhost = await fetch(base('/token'), { headers: { host: 'localhost' } })
  expect(bareLocalhost.status).toBe(200)

  const remote = await fetch(base('/token'), { headers: { host: `my-mac.local:${port}` } })
  expect(remote.status).toBe(403)
  expect(await remote.json()).toEqual({ error: 'only available from localhost on this computer' })
})

// #59: Tailscale Serve connects from 127.0.0.1 for a remote device, so a
// loopback peer alone must not get the token.
test.each([
  ['X-Forwarded-For', { 'x-forwarded-for': '100.101.102.103' }],
  ['X-Forwarded-Host', { 'x-forwarded-host': 'my-mac.tailnet.ts.net' }],
  ['X-Forwarded-Proto', { 'x-forwarded-proto': 'https' }],
  ['Forwarded', { forwarded: 'for=100.101.102.103;proto=https' }],
  ['Tailscale-User-Login', { 'tailscale-user-login': 'someone@example.com' }],
  ['Tailscale-User-Name', { 'tailscale-user-name': 'Someone' }],
  ['X-Real-IP', { 'x-real-ip': '100.101.102.103' }],
  ['Via', { via: '1.1 proxy' }],
])('token is refused to a request with the proxy header %s, even with Host: localhost', async (_name, headers) => {
  const res = await fetch(`http://localhost:${port}/token`, { headers })
  expect(res.status).toBe(403)
  expect(JSON.stringify(await res.json())).not.toContain(TOKEN)
})

test.each([
  ['a tailnet name', 'my-mac.tailnet.ts.net'],
  ['a LAN name', 'my-mac.local'],
  ['a LAN IP', '192.168.1.20:18790'],
  ['a Tailscale IP', '100.101.102.103'],
  ['localhost on another port', 'localhost:1'],
  ['a rebinding name', 'localhost.evil.example'],
])('token is refused to Host %s', async (_name, host) => {
  const res = await fetch(base('/token'), { headers: { host } })
  expect(res.status).toBe(403)
})

test('token is refused to a non-loopback peer, even with Host: localhost', async () => {
  const lan = Object.values(networkInterfaces())
    .flat()
    .find(n => n && n.family === 'IPv4' && !n.internal)?.address
  if (!lan) return // no LAN address on this machine: local.test.ts covers the peer check
  const res = await fetch(`http://${lan}:${port}/token`, { headers: { host: `localhost:${port}` } })
  expect(res.status).toBe(403)
})

test('the dashboard and local-ip are local-only too', async () => {
  expect((await fetch(`http://localhost:${port}/`)).status).toBe(200)
  for (const path of ['/', '/local-ip']) {
    expect((await fetch(base(path), { headers: { 'tailscale-user-login': 'someone@example.com' } })).status).toBe(403)
    expect((await fetch(base(path), { headers: { host: 'my-mac.tailnet.ts.net' } })).status).toBe(403)
  }
})

test('the phone routes still work through a proxy with the token', async () => {
  const proxied = { 'x-forwarded-for': '100.101.102.103', 'tailscale-user-login': 'someone@example.com', host: 'my-mac.tailnet.ts.net' }
  expect((await fetch(base('/health'), { headers: proxied })).status).toBe(200)
  expect((await fetch(base('/activity'), { headers: proxied })).status).toBe(401)
  expect((await fetch(base('/activity'), { headers: { ...proxied, ...auth } })).status).toBe(200)
})

test('local-ip lists non-internal IPv4 addresses', async () => {
  const res = await fetch(base('/local-ip'))
  expect(res.status).toBe(200)
  const body = (await res.json()) as { ips: string[]; preferred: string }
  expect(Array.isArray(body.ips)).toBe(true)
  expect(body.preferred).toBe(body.ips[0] ?? 'unknown')
})

test('activity refuses without the token', async () => {
  expect((await fetch(base('/activity'))).status).toBe(401)
})

test('config/tts refuses without the token and needs a key', async () => {
  expect((await fetch(base('/config/tts'), { method: 'POST', body: '{}' })).status).toBe(401)
  const res = await fetch(base('/config/tts'), { method: 'POST', headers: auth, body: '{}' })
  expect(res.status).toBe(400)
  expect(await res.json()).toEqual({ error: 'missing key' })
})

test('send-sms refuses without the token and needs a phone and a message', async () => {
  expect((await fetch(base('/send-sms'), { method: 'POST', body: '{}' })).status).toBe(401)
  const res = await fetch(base('/send-sms'), {
    method: 'POST',
    headers: auth,
    body: JSON.stringify({ phone: '+33600000000' }),
  })
  expect(res.status).toBe(400)
  expect(await res.json()).toEqual({ error: 'missing phone or message' })
})

test('CORS preflight is answered', async () => {
  const res = await fetch(base('/anything'), { method: 'OPTIONS' })
  expect(res.status).toBe(200)
  expect(res.headers.get('access-control-allow-origin')).toBe('*')
  expect(res.headers.get('access-control-allow-methods')).toBe('GET, POST, OPTIONS')
  expect(res.headers.get('access-control-allow-headers')).toBe('content-type')
})

test('CORS preflight on a token route still needs the token', async () => {
  // The token check runs before the preflight, so a guarded path answers 401.
  for (const path of ['/upload', '/message', '/files/sample.mp3']) {
    expect((await fetch(base(path), { method: 'OPTIONS' })).status).toBe(401)
  }
  expect((await fetch(base('/upload'), { method: 'OPTIONS', headers: auth })).status).toBe(200)
})

test('root serves the status page; unknown paths are 404', async () => {
  const res = await fetch(base('/'))
  expect(res.status).toBe(200)
  expect(res.headers.get('content-type')).toBe('text/html; charset=utf-8')
  expect(await res.text()).toBe(readFileSync(join(import.meta.dir, 'status.html'), 'utf8'))
  expect((await fetch(base('/nope'))).status).toBe(404)
  expect((await fetch(base('/upload'), { headers: auth })).status).toBe(404) // GET is not a route
})

// ── WebSocket ───────────────────────────────────────────────────────────────

test('websocket refuses without the token', async () => {
  const res = await fetch(base('/ws'))
  expect(res.status).toBe(401)
})

test('websocket upgrade accepts the bearer header', async () => {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`, { headers: auth } as unknown as string[])
  const first = await new Promise<Record<string, unknown>>((resolve, reject) => {
    ws.onmessage = ev => resolve(JSON.parse(String(ev.data)))
    ws.onerror = () => reject(new Error('websocket error'))
  })
  expect(first).toEqual({ type: 'status', status: 'connected' })
  const health = (await (await fetch(base('/health'))).json()) as { clients: number }
  expect(health.clients).toBeGreaterThanOrEqual(1)
  ws.close()
})

test('websocket text message is delivered to Claude', async () => {
  const { ws } = await openPhone()
  const note = nextChannelNote('ws-1')
  ws.send(JSON.stringify({ id: 'ws-1', text: '  spoken words  ', source: 'rayban' }))
  const n = await note
  expect(n.content).toBe('spoken words')
  expect(n.meta).toMatchObject({ source: 'rayban', message_id: 'ws-1' })
  expect(n.meta.file_path).toBeUndefined()
  ws.close()
})

test('websocket base64 image is saved as a Frame, not delivered', async () => {
  const { ws } = await openPhone()
  const before = seenNotes.length
  ws.send(JSON.stringify({ id: 'ws-2', image: Buffer.from([0xff, 0xd8, 0xff, 4]).toString('base64') }))
  const note = nextChannelNote('ws-2b')
  ws.send(JSON.stringify({ id: 'ws-2b', text: 'after the frame' }))
  const n = await note
  expect(n.meta.file_path).toBeUndefined()
  expect(seenNotes.slice(before).map(x => x.meta.message_id)).toEqual(['ws-2b'])
  const saved = inboxFiles().filter(f => f.endsWith('-iphone.jpg'))
  expect(saved.map(f => [...readFileSync(join(stateDir, 'inbox', f))])).toContainEqual([0xff, 0xd8, 0xff, 4])
  ws.close()
})

test('websocket ignores blank messages and bad JSON', async () => {
  const { ws, messages } = await openPhone()
  const before = seenNotes.length
  ws.send(JSON.stringify({ id: 'ws-blank', text: '   ' }))
  ws.send('not json')
  const note = nextChannelNote('ws-after')
  ws.send(JSON.stringify({ id: 'ws-after', text: 'after' }))
  await note
  expect(seenNotes.slice(before).map(n => n.meta.message_id)).toEqual(['ws-after'])
  expect(messages).toEqual([{ type: 'status', status: 'connected' }])
  ws.close()
})

// ── First-run onboarding (#35) ──

test('onboarding: the spec report needs the token and reports this computer', async () => {
  const base = `http://127.0.0.1:${port}`
  expect((await fetch(`${base}/onboarding/specs`)).status).toBe(401)
  const res = await fetch(`${base}/onboarding/specs`, { headers: { authorization: `Bearer ${TOKEN}` } })
  expect(res.status).toBe(200)
  const specs = (await res.json()) as Record<string, any>
  expect(specs.platform).toBe(process.platform)
  expect(specs.ramGb).toBeGreaterThan(0)
  expect(typeof specs.os).toBe('string')
  expect(typeof specs.chip).toBe('string')
  expect(Array.isArray(specs.gpus)).toBe(true)
  expect(specs.freeDiskGb).toBeGreaterThanOrEqual(0)
  expect(specs.ollama.running).toBe(false) // nothing listens on port 9
  expect(typeof specs.recommendation.why).toBe('string')
})

test('onboarding: the Ollama Brain is written to the gateway .env', async () => {
  const res = await fetch(`http://127.0.0.1:${port}/onboarding/use`, {
    method: 'POST',
    headers: { authorization: `Bearer ${TOKEN}`, 'content-type': 'application/json' },
    body: JSON.stringify({ model: 'gemma4:e2b' }),
  })
  expect(res.status).toBe(200)
  const env = readFileSync(join(stateDir, 'server.env'), 'utf8')
  expect(env).toContain('OLLAMA_MODEL=gemma4:e2b')
  expect(env).toContain('BRAIN_CHOICES=ollama')
})
