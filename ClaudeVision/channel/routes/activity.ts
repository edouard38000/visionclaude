// /activity: the last 50 messages, for the status page.
import { activityLog } from '../activity'
import { checkAuth, unauthorized } from '../auth'
import type { Route } from './route'

export const activityRoute: Route = (req, url) => {
  if (url.pathname !== '/activity') return null
  if (!checkAuth(req)) return unauthorized()
  return Response.json({ activity: activityLog })
}
