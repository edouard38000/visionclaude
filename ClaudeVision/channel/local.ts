// Is this request from a browser on this computer? The dashboard (/), /token
// and /local-ip answer only then (#59): the token must never reach the tailnet
// or the LAN.
//
// A loopback peer is not enough on its own: Tailscale Serve (and any reverse
// proxy) connects from 127.0.0.1 on behalf of a remote device, and adds
// X-Forwarded-For / Tailscale-User-* headers. A Host other than localhost is a
// remote name or a DNS rebinding, so it is refused too.

/** Headers a proxy adds: any of them means the request came from elsewhere. */
const PROXY_HEADER = /^(x-forwarded-|tailscale-)|^(forwarded|x-real-ip|via|x-client-ip|true-client-ip|cf-connecting-ip)$/i

const LOCAL_HOSTNAMES = ['localhost', '127.0.0.1', '[::1]']

/** 127.0.0.0/8, ::1, or an IPv4-mapped loopback (::ffff:127.x.y.z). */
export function isLoopbackAddress(address: string | null | undefined): boolean {
  if (!address) return false
  const a = address.toLowerCase().replace(/^::ffff:/, '')
  return a === '::1' || /^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(a)
}

/** localhost, 127.0.0.1 or [::1], bare or with this server's port. */
export function isLocalHost(host: string | null, port: number): boolean {
  if (!host) return false
  const h = host.toLowerCase()
  return LOCAL_HOSTNAMES.some(name => h === name || h === `${name}:${port}`)
}

/** The proxy header a request carries, if any. */
export function proxyHeader(headers: Headers): string | null {
  for (const name of headers.keys()) if (PROXY_HEADER.test(name)) return name
  return null
}

/**
 * Why a request is not from this computer, or null when it is: a loopback
 * peer, no proxy header, and a localhost Host.
 */
export function notFromThisComputer(req: Request, peer: string | null | undefined, port: number): string | null {
  if (!isLoopbackAddress(peer)) return 'peer is not loopback'
  const proxied = proxyHeader(req.headers)
  if (proxied) return `proxy header ${proxied}`
  if (!isLocalHost(req.headers.get('host'), port)) return 'host is not localhost'
  return null
}
