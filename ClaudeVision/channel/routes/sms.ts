// /send-sms: send an iMessage from the computer (macOS only; 501 elsewhere).
import { logActivity } from '../activity'
import { checkAuth, unauthorized } from '../auth'
import { sendIMessage } from '../platform'
import type { Route } from './route'

export const sendSmsRoute: Route = async (req, url) => {
  if (url.pathname !== '/send-sms' || req.method !== 'POST') return null
  if (!checkAuth(req)) return unauthorized()
  try {
    const body = (await req.json()) as { phone?: string; message?: string }
    if (!body.phone || !body.message) {
      return Response.json({ error: 'missing phone or message' }, { status: 400 })
    }
    // Support both phone numbers and email addresses (Apple ID)
    const recipient = body.phone.includes('@')
      ? body.phone.trim() // email — use as-is
      : body.phone.replace(/[^0-9+]/g, '') // phone — strip non-numeric
    const sent = await sendIMessage(recipient, body.message)
    if (sent.ok) {
      logActivity({
        ts: new Date().toISOString(),
        direction: 'out',
        source: 'imessage',
        text: `→ ${recipient}: ${body.message.slice(0, 60)}`,
      })
      return Response.json({ ok: true, method: 'imessage' })
    }
    // 501 when the computer can't send iMessages at all (not macOS)
    return Response.json({ ok: false, error: sent.error }, { status: sent.unsupported ? 501 : 500 })
  } catch (e) {
    return Response.json({ error: String(e) }, { status: 500 })
  }
}
