// The HTTP routes, tried in order: the first that answers wins. The order is
// part of the behaviour (e.g. /files/ is served before the token check, and
// the token check runs before the CORS preflight), so keep it when adding one.
import type { Server } from 'bun'
import { checkAuth, unauthorized } from '../auth'
import { activityRoute } from './activity'
import { filesRoute } from './files'
import { healthRoute, localIpRoute } from './health'
import { messageRoute, uploadRoute } from './inbound'
import { corsRoute, statusPageRoute } from './page'
import { type Route, UPGRADED } from './route'
import { sendSmsRoute } from './sms'
import { socketRoute } from './socket'
import { tokenRoute } from './token'
import { ttsConfigRoute } from './tts-config'
import { voiceRoute } from './voice'

export { socketHandler } from './socket'

/** Token check for /upload, /message and anything under /files/ not already served. */
const authGuard: Route = (req, url) =>
  ['/upload', '/message', '/files/'].some(p => url.pathname.startsWith(p)) && !checkAuth(req)
    ? unauthorized()
    : null

const routes: Route[] = [
  socketRoute,
  healthRoute,
  localIpRoute,
  tokenRoute,
  filesRoute,
  authGuard,
  uploadRoute,
  messageRoute,
  voiceRoute,
  activityRoute,
  sendSmsRoute,
  corsRoute,
  ttsConfigRoute,
  statusPageRoute,
]

/** Bun.serve's fetch: undefined once a request was upgraded to a WebSocket. */
export async function handleRequest(req: Request, server: Server<undefined>): Promise<Response | undefined> {
  const url = new URL(req.url)
  for (const route of routes) {
    const res = await route(req, url, server)
    if (res === UPGRADED) return undefined
    if (res) return res
  }
  return new Response('404', { status: 404 })
}
