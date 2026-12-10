// The Reply voice: ElevenLabs text-to-speech, streamed to the phone as it
// arrives (spec #2, ticket #7). Off when no ElevenLabs key is set.
//
// `reply` registers its text with prepareVoice() and sends the phone a
// /voice/<id> URL at once; the phone's first GET on it opens ElevenLabs' HTTP
// stream endpoint (plain fetch, no SDK) and the audio bytes are passed on as
// they arrive. ElevenLabs is called once per reply: the bytes are kept, and any
// further GET for the same id replays them and follows the live stream. The
// iOS player (AudioStreaming) needs that: it sends a `Range: bytes=0-1` probe,
// cancels it once the headers arrive, then opens the real GET (issue #51). Models are tried in order (ELEVENLABS_MODEL, default eleven_v4_turbo,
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
/** How long a reply's audio stays replayable after ElevenLabs finished it. */
const KEEP_AFTER_DONE_MS = 2 * 60_000
/**
 * How long ElevenLabs keeps streaming once no phone request is reading it.
 * Covers the gap between AudioStreaming's cancelled probe and its real GET (and
 * a reconnect); past it, the phone has hung up and no more credits are spent.
 */
export const VOICE_GRACE_MS = 5_000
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

type Run = {
  /** Settles once ElevenLabs answered: the model that streams, or undefined when every model failed. */
  ready: Promise<string | undefined>
  chunks: Uint8Array[]
  done: boolean
  failed: boolean
  /** Wakes the phone requests waiting for more bytes. */
  wake: Set<() => void>
  /** Phone requests waiting for headers or reading the body. */
  readers: number
  upstream: AbortController
  graceTimer?: ReturnType<typeof setTimeout>
}

type Voice = { text: string; expires: number; run?: Run }

const voices = new Map<string, Voice>()

/**
 * Registers `text` to be spoken and returns the phone's URL for its audio
 * (`/voice/<id>`), or undefined when the voice is off. Nothing is sent to
 * ElevenLabs until the phone asks for that URL.
 */
export function prepareVoice(text: string): string | undefined {
  if (!elevenLabsKey || !text.trim()) return undefined
  const now = Date.now()
  for (const [id, v] of voices) {
    if (v.expires < now && (!v.run || v.run.done || v.run.failed)) voices.delete(id)
  }
  const id = crypto.randomUUID()
  voices.set(id, { text: text.slice(0, MAX_CHARS), expires: now + PENDING_TTL_MS })
  return `/voice/${id}`
}

/**
 * Streams the audio of a prepared reply. ElevenLabs is called once per id; a
 * repeated request replays the bytes already received, then follows the live
 * stream. Answers 404 for an unknown or expired id and 502 (with
 * `fallback: "device"`) when every model failed. `phoneGone` is the phone's
 * request signal: when no phone request is left, no further model is tried and,
 * after VOICE_GRACE_MS, the ElevenLabs stream is cancelled.
 */
export async function streamVoice(id: string, phoneGone?: AbortSignal): Promise<Response> {
  const v = voices.get(id)
  if (!v || (v.expires < Date.now() && !v.run)) {
    voices.delete(id)
    return Response.json({ error: 'unknown voice id' }, { status: 404 })
  }
  const isFirst = !v.run
  const run = (v.run ??= newRun())
  attach(run)
  if (isFirst) run.ready = callElevenLabs(id, v, run)
  let attached = true
  const detachOnce = () => {
    if (!attached) return
    attached = false
    detach(run)
  }
  phoneGone?.addEventListener('abort', detachOnce, { once: true })

  const model = await run.ready
  if (!model || phoneGone?.aborted) {
    phoneGone?.removeEventListener('abort', detachOnce)
    detachOnce()
    return Response.json({ error: 'voice unavailable', fallback: 'device' }, { status: 502 })
  }

  let sent = 0
  const body = new ReadableStream<Uint8Array>({
    async pull(c) {
      while (sent >= run.chunks.length && !run.done && !run.failed) {
        await new Promise<void>(r => run.wake.add(r))
      }
      if (sent < run.chunks.length) {
        c.enqueue(run.chunks[sent++])
        return
      }
      phoneGone?.removeEventListener('abort', detachOnce)
      detachOnce()
      if (run.failed) c.error(new Error('voice stream broke'))
      else c.close()
    },
    cancel() {
      phoneGone?.removeEventListener('abort', detachOnce)
      detachOnce()
    },
  })
  return new Response(body, {
    headers: {
      'content-type': 'audio/mpeg',
      'cache-control': 'no-store',
      // No byte ranges: a probe or a reconnect asks for the whole audio again.
      'accept-ranges': 'none',
      'x-voice-model': model,
    },
  })
}

function attach(run: Run) {
  run.readers++
  clearTimeout(run.graceTimer)
  run.graceTimer = undefined
}

function detach(run: Run) {
  run.readers--
  if (run.readers > 0 || run.done || run.failed) return
  clearTimeout(run.graceTimer)
  run.graceTimer = setTimeout(() => {
    if (run.readers > 0 || run.done || run.failed) return
    log('🔇 Reply voice: the phone hung up, ElevenLabs cancelled')
    run.upstream.abort()
  }, VOICE_GRACE_MS)
}

function wakeAll(run: Run) {
  const waiting = [...run.wake]
  run.wake.clear()
  for (const w of waiting) w()
}

function newRun(): Run {
  return {
    ready: Promise.resolve(undefined),
    chunks: [],
    done: false,
    failed: false,
    wake: new Set(),
    readers: 0,
    upstream: new AbortController(),
  }
}

/**
 * Calls ElevenLabs for one reply (models in order), keeps its bytes as they
 * arrive, and settles with the model that streams (undefined when none did).
 */
async function callElevenLabs(id: string, v: Voice, run: Run): Promise<string | undefined> {
  const base = (process.env.ELEVENLABS_BASE_URL || 'https://api.elevenlabs.io').replace(/\/+$/, '')
  const voice = process.env.ELEVENLABS_VOICE_ID || DEFAULT_VOICE
  const url = `${base}/v1/text-to-speech/${encodeURIComponent(voice)}/stream?output_format=${OUTPUT_FORMAT}`

  for (const model of voiceModels()) {
    // Every phone request hung up before any audio: try no further model.
    if (run.readers <= 0 || run.upstream.signal.aborted) break
    const attempt = new AbortController()
    const timer = setTimeout(() => attempt.abort(), CONNECT_TIMEOUT_MS)
    try {
      const resp = await fetch(url, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'xi-api-key': elevenLabsKey },
        body: JSON.stringify({
          text: v.text,
          model_id: model,
          voice_settings: { stability: 0.5, similarity_boost: 0.75 },
        }),
        signal: AbortSignal.any([attempt.signal, run.upstream.signal]),
      })
      clearTimeout(timer)
      if (resp.ok && resp.body) {
        log(`🔊 Reply voice streaming (${model})`)
        pump(id, v, run, resp.body)
        return model
      }
      log(`TTS error (${model}): ${resp.status}`)
      await resp.body?.cancel()
    } catch (e) {
      clearTimeout(timer)
      log(`TTS error (${model}): ${e}`)
    }
  }
  run.failed = true
  voices.delete(id)
  wakeAll(run)
  return undefined
}

/** Reads ElevenLabs' body into the run, waking the phone requests on each chunk. */
async function pump(id: string, v: Voice, run: Run, body: ReadableStream<Uint8Array>) {
  const reader = body.getReader()
  const onAbort = () => reader.cancel().catch(() => {})
  run.upstream.signal.addEventListener('abort', onAbort, { once: true })
  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) break
      if (value?.length) run.chunks.push(value)
      wakeAll(run)
    }
    if (run.upstream.signal.aborted) throw new Error('cancelled')
    run.done = true
    v.expires = Date.now() + KEEP_AFTER_DONE_MS
  } catch (e) {
    if (!run.upstream.signal.aborted) log(`TTS stream broke: ${e}`)
    run.failed = true
    voices.delete(id)
  } finally {
    run.upstream.signal.removeEventListener('abort', onAbort)
    clearTimeout(run.graceTimer)
    wakeAll(run)
  }
}
