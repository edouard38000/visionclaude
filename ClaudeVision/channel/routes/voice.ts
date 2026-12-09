// /voice/<id>: the Reply voice audio, streamed as ElevenLabs makes it (see
// voice.ts). Needs the token, as a bearer header or ?token=.
import { checkAuth, unauthorized } from '../auth'
import { streamVoice } from '../voice'
import type { Route } from './route'

export const voiceRoute: Route = (req, url) => {
  if (!url.pathname.startsWith('/voice/')) return null
  if (!checkAuth(req)) return unauthorized()
  if (req.method !== 'GET') return new Response('method not allowed', { status: 405 })
  const id = url.pathname.slice('/voice/'.length)
  if (!/^[0-9a-f-]{36}$/.test(id)) return new Response('bad', { status: 400 })
  return streamVoice(id, req.signal)
}
