// /token: the channel token, so the dashboard can show it. Only to this
// computer: localOnlyGuard (local-only.ts) runs before it.
import { CHANNEL_TOKEN } from '../auth'
import type { Route } from './route'

export const tokenRoute: Route = (_req, url) => {
  if (url.pathname !== '/token') return null
  return Response.json({ token: CHANNEL_TOKEN })
}
