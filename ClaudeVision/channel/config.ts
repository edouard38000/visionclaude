// Where the channel server listens and keeps its files. Loading this module
// also loads the state dir's .env (ElevenLabs key, voice), without overriding
// variables already set in the environment.
import { readFileSync } from 'fs'
import { homedir } from 'os'
import { join } from 'path'

export const PORT = Number(process.env.VISIONCLAUDE_PORT ?? 18790)
export const STATE_DIR =
  process.env.VISIONCLAUDE_STATE_DIR ?? join(homedir(), '.claude', 'channels', 'visionclaude')
export const INBOX_DIR = join(STATE_DIR, 'inbox') // images from phone
export const OUTBOX_DIR = join(STATE_DIR, 'outbox') // what /files/ serves
export const ENV_FILE = join(STATE_DIR, '.env')

try {
  for (const line of readFileSync(ENV_FILE, 'utf8').split('\n')) {
    const m = line.match(/^(\w+)=(.*)$/)
    if (m && process.env[m[1]] === undefined) process.env[m[1]] = m[2]
  }
} catch {}
