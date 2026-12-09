// The Reply voice: ElevenLabs text-to-speech, streamed to the phone as it
// arrives (spec #2, ticket #7). Off when no ElevenLabs key is set.
//
// `reply` registers its text with prepareVoice() and sends the phone a
// /voice/<id> URL at once; the phone's GET on it opens ElevenLabs' HTTP stream
// endpoint (plain fetch, no SDK) and the audio bytes are passed on as they
// arrive. Models are tried in order (ELEVENLABS_MODEL, default eleven_v4_turbo,
// then ELEVENLABS_FALLBACK_MODEL, default eleven_flash_v2_5); when every model
// fails the route answers 502 and the phone speaks with its own voice.
//
// Settings, from the environment or the state dir's .env (see config.ts):
//   ELEVENLABS_API_KEY        the key (also set live by POST /config/tts)
//   ELEVENLABS_VOICE_ID       the voice (default Charlotte)
//   ELEVENLABS_MODEL          first model to try
//   ELEVENLABS_FALLBACK_MODEL model tried when the first fails
//   ELEVENLABS_BASE_URL       API base URL (tests point it at a local stub)
import './config' // loads the state dir's .env before the settings below are read
import { log } from './log'

let elevenLabsKey = process.env.ELEVENLABS_API_KEY ?? ''

const DEFAULT_VOICE = 'XB0fDUnXU5powFXDhCwa' // Charlotte
const DEFAULT_MODEL = 'eleven_v4_turbo'
const DEFAULT_FALLBACK_MODEL = 'eleven_flash_v2_5'
const OUTPUT_FORMAT = 'mp3_44100_128'
/** Longest text sent to ElevenLabs (credits are per character). */
const MAX_CHARS = 2000
/** How long a /voice/<id> URL stays valid if the phone never asks for it. */
const PENDING_TTL_MS = 5 * 60_000
/**
 * How long to wait for ElevenLabs' response headers before trying the next
 * model. Both models together stay inside the phone's wait for first audio
 * (StreamedVoicePlayer.startTimeout, 10 s), so the fallback model can still play.
 */
const CONNECT_TIMEOUT_MS = 4_000

export function voiceEnabled(): boolean {
  return !!elevenLabsKey
}

/** Uses a new ElevenLabs key at once, without a restart. */
export function setVoiceKey(key: string) {
  elevenLabsKey = key
  process.env.ELEVENLABS_API_KEY = key
}

/** The models to try, in order, without repeats. */
export function voiceModels(): string[] {
  const first = process.env.ELEVENLABS_MODEL || DEFAULT_MODEL
  const second = process.env.ELEVENLABS_FALLBACK_MODEL || DEFAULT_FALLBACK_MODEL
  return first === second ? [first] : [first, second]
}

const pending = new Map<string, { text: string; expires: number }>()

/**
 * Registers `text` to be spoken and returns the phone's URL for its audio
 * (`/voice/<id>`), or undefined when the voice is off. Nothing is sent to
 * ElevenLabs until the phone asks for that URL.
 */
export function prepareVoice(text: string): string | undefined {
  if (!elevenLabsKey || !text.trim()) return undefined
  const now = Date.now()
  for (const [id, p] of pending) if (p.expires < now) pending.delete(id)
  const id = crypto.randomUUID()
  pending.set(id, { text: text.slice(0, MAX_CHARS), expires: now + PENDING_TTL_MS })
  return `/voice/${id}`
}

/**
 * Streams the audio of a prepared reply. Each id is used once, so a replayed
 * or repeated request never spends credits twice. Answers 404 for an unknown
 * or expired id and 502 (with `fallback: "device"`) when every model failed.
 * `phoneGone` is the phone's request signal: once the phone hangs up, no
 * further model is tried.
 */
export async function streamVoice(id: string, phoneGone?: AbortSignal): Promise<Response> {
  const p = pending.get(id)
  pending.delete(id)
  if (!p || p.expires < Date.now()) return Response.json({ error: 'unknown voice id' }, { status: 404 })

  const base = (process.env.ELEVENLABS_BASE_URL || 'https://api.elevenlabs.io').replace(/\/+$/, '')
  const voice = process.env.ELEVENLABS_VOICE_ID || DEFAULT_VOICE
  const url = `${base}/v1/text-to-speech/${encodeURIComponent(voice)}/stream?output_format=${OUTPUT_FORMAT}`

  for (const model of voiceModels()) {
    if (phoneGone?.aborted) break
    const abort = new AbortController()
    const timer = setTimeout(() => abort.abort(), CONNECT_TIMEOUT_MS)
    const onGone = () => abort.abort()
    phoneGone?.addEventListener('abort', onGone, { once: true })
    try {
      const resp = await fetch(url, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'xi-api-key': elevenLabsKey },
        body: JSON.stringify({
          text: p.text,
          model_id: model,
          voice_settings: { stability: 0.5, similarity_boost: 0.75 },
        }),
        signal: abort.signal,
      })
      clearTimeout(timer)
      // A phone that hangs up from here on cancels the passed-through body instead.
      phoneGone?.removeEventListener('abort', onGone)
      if (resp.ok && resp.body) {
        log(`🔊 Reply voice streaming (${model})`)
        // The upstream body is handed on as is: each chunk reaches the phone as
        // it arrives, and a phone that hangs up cancels the upstream request.
        return new Response(resp.body, {
          headers: {
            'content-type': 'audio/mpeg',
            'cache-control': 'no-store',
            'x-voice-model': model,
          },
        })
      }
      log(`TTS error (${model}): ${resp.status}`)
      await resp.body?.cancel()
    } catch (e) {
      clearTimeout(timer)
      phoneGone?.removeEventListener('abort', onGone)
      log(`TTS error (${model}): ${e}`)
    }
  }
  return Response.json({ error: 'voice unavailable', fallback: 'device' }, { status: 502 })
}
