// /config/tts: save the ElevenLabs key to the state dir's .env and use it at once.
import { mkdirSync, readFileSync, writeFileSync } from 'fs'
import { checkAuth, unauthorized } from '../auth'
import { ENV_FILE, STATE_DIR } from '../config'
import { log } from '../log'
import { setVoiceKey } from '../voice'
import type { Route } from './route'

export const ttsConfigRoute: Route = async (req, url) => {
  if (url.pathname !== '/config/tts' || req.method !== 'POST') return null
  if (!checkAuth(req)) return unauthorized()
  try {
    const body = (await req.json()) as { key?: string }
    if (!body.key) return Response.json({ error: 'missing key' }, { status: 400 })
    mkdirSync(STATE_DIR, { recursive: true })
    // Read existing .env, update or add ELEVENLABS_API_KEY
    let envContent = ''
    try {
      envContent = readFileSync(ENV_FILE, 'utf8')
    } catch {}
    if (envContent.includes('ELEVENLABS_API_KEY=')) {
      envContent = envContent.replace(/ELEVENLABS_API_KEY=.*/, `ELEVENLABS_API_KEY=${body.key}`)
    } else {
      envContent += `\nELEVENLABS_API_KEY=${body.key}`
    }
    writeFileSync(ENV_FILE, envContent.trim() + '\n')
    setVoiceKey(body.key)
    log(`🎙 ElevenLabs key updated (live, no restart needed)`)
    return Response.json({ ok: true, applied: true })
  } catch (e) {
    return Response.json({ error: String(e) }, { status: 500 })
  }
}
