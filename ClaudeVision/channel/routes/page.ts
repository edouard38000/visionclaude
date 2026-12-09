// CORS preflight, and the status page at /.
import { readFileSync } from 'fs'
import { join } from 'path'
import type { Route } from './route'

export const corsRoute: Route = req => {
  if (req.method !== 'OPTIONS') return null
  return new Response(null, {
    headers: {
      'access-control-allow-origin': '*',
      'access-control-allow-methods': 'GET, POST, OPTIONS',
      'access-control-allow-headers': 'content-type',
    },
  })
}

export const statusPageRoute: Route = (_req, url) => {
  if (url.pathname !== '/') return null
  try {
    const html = readFileSync(join(import.meta.dir, '..', 'status.html'), 'utf8')
    return new Response(html, { headers: { 'content-type': 'text/html; charset=utf-8' } })
  } catch {
    return new Response('Status page not found', { status: 500 })
  }
}
