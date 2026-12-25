// /files/<name>: files from the outbox. Nothing puts files there any more (the
// Reply voice streams from /voice/<id>); this serves what older versions left.
// Behind the token check (authGuard in routes/index.ts runs first).
import { readFileSync } from 'fs'
import { extname, join } from 'path'
import { OUTBOX_DIR } from '../config'
import type { Route } from './route'

function mime(ext: string) {
  const m: Record<string, string> = {
    '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png',
    '.gif': 'image/gif', '.webp': 'image/webp', '.mp3': 'audio/mpeg',
    '.mp4': 'video/mp4', '.pdf': 'application/pdf', '.txt': 'text/plain',
  }
  return m[ext] ?? 'application/octet-stream'
}

export const filesRoute: Route = (_req, url) => {
  if (!url.pathname.startsWith('/files/')) return null
  const f = url.pathname.slice(7)
  if (f.includes('..') || f.includes('/')) return new Response('bad', { status: 400 })
  try {
    return new Response(readFileSync(join(OUTBOX_DIR, f)), {
      headers: {
        'content-type': mime(extname(f).toLowerCase()),
        'access-control-allow-origin': '*',
      },
    })
  } catch {
    return new Response('404', { status: 404 })
  }
}
