// /token: the channel token, only to localhost so the user can grab it.
import { CHANNEL_TOKEN } from '../auth'
import type { Route } from './route'

export const tokenRoute: Route = (req, url) => {
  if (url.pathname !== '/token') return null
  const reqHost = req.headers.get('host') ?? ''
  const isLocal = reqHost.startsWith('localhost') || reqHost.startsWith('127.0.0.1')
  if (!isLocal) {
    return Response.json({ error: 'token only available from localhost' }, { status: 403 })
  }
  return Response.json({ token: CHANNEL_TOKEN })
}
