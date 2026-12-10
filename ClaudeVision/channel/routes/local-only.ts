// The dashboard (/), /token and /local-ip: only to a browser on this computer
// (see local.ts). The phone never needs them: it already has the token.
import { notFromThisComputer } from '../local'
import { log } from '../log'
import type { Route } from './route'

const LOCAL_ONLY_PATHS = new Set(['/', '/token', '/local-ip'])

export const localOnlyGuard: Route = (req, url, server) => {
  if (!LOCAL_ONLY_PATHS.has(url.pathname)) return null
  const why = notFromThisComputer(req, server.requestIP(req)?.address, server.port ?? 0)
  if (!why) return null
  log(`🚫 ${url.pathname} refused: ${why}`)
  return Response.json({ error: 'only available from localhost on this computer' }, { status: 403 })
}
