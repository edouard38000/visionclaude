// The channel token the phone must send, as "Authorization: Bearer <token>"
// or "?token=<token>".
import { mkdirSync, readFileSync, writeFileSync } from 'fs'
import { join } from 'path'
import { STATE_DIR } from './config'

// Generate a random token on first run, save it, reuse on restarts
function loadOrCreateToken(): string {
  const tokenFile = join(STATE_DIR, '.channel-token')
  try {
    const existing = readFileSync(tokenFile, 'utf8').trim()
    if (existing.length >= 16) return existing
  } catch {}
  // Generate a 32-char hex token
  const token = Array.from(crypto.getRandomValues(new Uint8Array(16)))
    .map(b => b.toString(16).padStart(2, '0'))
    .join('')
  mkdirSync(STATE_DIR, { recursive: true })
  writeFileSync(tokenFile, token, { mode: 0o600 })
  return token
}

export const CHANNEL_TOKEN = process.env.VISIONCLAUDE_TOKEN ?? loadOrCreateToken()

export function checkAuth(req: Request): boolean {
  if (req.headers.get('authorization') === `Bearer ${CHANNEL_TOKEN}`) return true
  return new URL(req.url).searchParams.get('token') === CHANNEL_TOKEN
}

export function unauthorized(): Response {
  return Response.json(
    { error: 'unauthorized', hint: 'Set the channel token in iOS app Settings → Channel Token' },
    { status: 401 },
  )
}
