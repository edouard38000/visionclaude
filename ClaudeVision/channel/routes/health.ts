// /health and /local-ip: no token needed.
import { networkInterfaces } from 'os'
import { clients } from '../phones'
import { voiceEnabled } from '../voice'
import type { Route } from './route'

export const healthRoute: Route = (_req, url) => {
  if (url.pathname !== '/health') return null
  return Response.json({
    status: 'ok',
    mode: 'channel',
    clients: clients.size,
    tts: voiceEnabled(),
    auth: 'required',
  })
}

export const localIpRoute: Route = (_req, url) => {
  if (url.pathname !== '/local-ip') return null
  const nets = networkInterfaces()
  const ips: string[] = []
  for (const name of Object.keys(nets)) {
    for (const net of nets[name] ?? []) {
      if (net.family === 'IPv4' && !net.internal) ips.push(net.address)
    }
  }
  return Response.json({ ips, preferred: ips[0] ?? 'unknown' })
}
