// /upload and /message: the phone's messages to Claude over HTTP.
// Both need the token; routes/index.ts checks it before they run.
import { mkdirSync, writeFileSync } from 'fs'
import { extname, join } from 'path'
import { logActivity } from '../activity'
import { deliver, type Source } from '../channel'
import { INBOX_DIR } from '../config'
import { log } from '../log'
import { clients, nextId } from '../phones'
import type { Route } from './route'

/** Image upload from the iOS app (multipart: id, text, source, image or file). */
export const uploadRoute: Route = async (req, url) => {
  if (url.pathname !== '/upload' || req.method !== 'POST') return null
  const form = await req.formData()
  const id = String(form.get('id') ?? nextId())
  const text = String(form.get('text') ?? '')
  const source = String(form.get('source') ?? 'iphone') as Source
  const f = form.get('image') ?? form.get('file')

  let image: { path: string; name: string } | undefined
  if (f instanceof File && f.size > 0) {
    mkdirSync(INBOX_DIR, { recursive: true })
    const ext = extname(f.name).toLowerCase() || '.jpg'
    const path = join(INBOX_DIR, `${Date.now()}-${source}${ext}`)
    writeFileSync(path, Buffer.from(await f.arrayBuffer()))
    image = { path, name: f.name }
    log(`📷 saved ${source} image: ${path} (${(f.size / 1024).toFixed(0)}KB)`)
  }

  deliver(id, text, source, image)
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
