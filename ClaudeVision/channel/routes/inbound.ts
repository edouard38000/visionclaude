// /upload and /message: the phone's messages to Claude over HTTP.
// Both need the token; routes/index.ts checks it before they run.
import { logActivity } from '../activity'
import { deliver, type Source } from '../channel'
import { storeUploadedFrame } from '../frames'
import { clients, nextId } from '../phones'
import type { Route } from './route'

/**
 * Upload from the iOS app (multipart: id, text, source, image or file). The
 * image becomes the newest Frame (frames.ts); the text, if any, is delivered
 * as an Utterance. An image with no text is a Frame only: nothing is delivered.
 */
export const uploadRoute: Route = async (req, url) => {
  if (url.pathname !== '/upload' || req.method !== 'POST') return null
  const form = await req.formData()
  const id = String(form.get('id') ?? nextId())
  const text = String(form.get('text') ?? '')
  const source = String(form.get('source') ?? 'iphone') as Source
  const f = form.get('image') ?? form.get('file')

  const hasImage = f instanceof File && f.size > 0
  if (hasImage) await storeUploadedFrame(f, source)
  if (text.trim() || !hasImage) deliver(id, text, source)
  return new Response(null, { status: 204 })
}

/** Text-only message (JSON: text, source, id). */
export const messageRoute: Route = async (req, url) => {
  if (url.pathname !== '/message' || req.method !== 'POST') return null
  const body = (await req.json()) as { text?: string; source?: string; id?: string }
  const id = body.id ?? nextId()
  const source = (body.source ?? 'iphone') as Source
  const text = body.text ?? ''
  deliver(id, text, source)
  logActivity({ ts: new Date().toISOString(), direction: 'in', source, text: text.slice(0, 100) })
  return Response.json({ ok: true, id, delivered_to: clients.size, clients: clients.size })
}
