// The HTTP routes, tried in order: the first that answers wins. The order is
// part of the behaviour (e.g. the token check runs before /upload, /message,
// /files/ and the CORS preflight, and the local-only guard before /, /token and
// /local-ip), so keep it when adding one.
import type { Server } from 'bun'
import { checkAuth, unauthorized } from '../auth'
import { activityRoute } from './activity'
import { filesRoute } from './files'
import { healthRoute, localIpRoute } from './health'
import { messageRoute, uploadRoute } from './inbound'
import { localOnlyGuard } from './local-only'
import { onboardingRoute } from './onboarding'
import { corsRoute, statusPageRoute } from './page'
import { type Route, UPGRADED } from './route'
import { sendSmsRoute } from './sms'
import { socketRoute } from './socket'
import { tokenRoute } from './token'
import { ttsConfigRoute } from './tts-config'
import { voiceRoute } from './voice'

export { socketHandler } from './socket'

/** Token check for /upload, /message, /files/ and /onboarding/ (bearer header or ?token=). */
const authGuard: Route = (req, url) =>
  ['/upload', '/message', '/files/', '/onboarding/'].some(p => url.pathname.startsWith(p)) && !checkAuth(req)
    ? unauthorized()
    : null

const routes: Route[] = [
  socketRoute,
  healthRoute,
  localOnlyGuard,
  localIpRoute,
  tokenRoute,
  authGuard,
  filesRoute,
  onboardingRoute,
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
