// Seam 1: the channel server's outside interface (spec #2, ticket #3).
// Starts server.ts as Claude Code would (MCP over stdio), on a free port with a
// temp state dir, and talks to it only from outside: HTTP, WebSocket, MCP tools.
import { afterAll, beforeAll, expect, test } from 'bun:test'
import { mkdtempSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'

const TOKEN = 'test-token-0123456789abcdef'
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
  port = freePort()
  const env: Record<string, string> = {}
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined) env[k] = v
  Object.assign(env, {
    VISIONCLAUDE_PORT: String(port),
    VISIONCLAUDE_STATE_DIR: stateDir,
    VISIONCLAUDE_TOKEN: TOKEN,
    VISIONCLAUDE_NO_BROWSER: '1',
    ELEVENLABS_API_KEY: '', // no paid calls: TTS stays off
  })
  client = new Client({ name: 'visionclaude-test', version: '0.0.0' })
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
