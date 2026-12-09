// The Reply voice: ElevenLabs text-to-speech, saved to the outbox and served
// from /files/. Off when no ElevenLabs key is set.
import { mkdirSync, writeFileSync } from 'fs'
import { join } from 'path'
import { OUTBOX_DIR } from './config'
import { log } from './log'

let elevenLabsKey = process.env.ELEVENLABS_API_KEY ?? ''
const ELEVENLABS_VOICE = process.env.ELEVENLABS_VOICE_ID ?? 'XB0fDUnXU5powFXDhCwa' // Charlotte
const ELEVENLABS_MODEL = 'eleven_flash_v2_5'

export function voiceEnabled(): boolean {
  return !!elevenLabsKey
}

/** Uses a new ElevenLabs key at once, without a restart. */
export function setVoiceKey(key: string) {
  elevenLabsKey = key
  process.env.ELEVENLABS_API_KEY = key
}

/** Speaks `text`; returns the /files/ URL of the audio, or undefined if off or failed. */
export async function generateTTS(text: string): Promise<string | undefined> {
  if (!elevenLabsKey) return undefined
  try {
    const resp = await fetch(`https://api.elevenlabs.io/v1/text-to-speech/${ELEVENLABS_VOICE}`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'xi-api-key': elevenLabsKey,
      },
      body: JSON.stringify({
        text: text.slice(0, 2000),
        model_id: ELEVENLABS_MODEL,
        voice_settings: { stability: 0.5, similarity_boost: 0.75 },
      }),
    })
    if (!resp.ok) {
      log(`TTS error: ${resp.status}`)
      return undefined
    }
    mkdirSync(OUTBOX_DIR, { recursive: true })
    const buf = Buffer.from(await resp.arrayBuffer())
    const name = `tts-${Date.now()}.mp3`
    writeFileSync(join(OUTBOX_DIR, name), buf)
    return `/files/${name}`
  } catch (e) {
    log(`TTS error: ${e}`)
    return undefined
  }
}
