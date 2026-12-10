// #59: who counts as "this computer" for the dashboard, /token and /local-ip.
import { expect, test } from 'bun:test'
import { isLocalHost, isLoopbackAddress, notFromThisComputer, proxyHeader } from './local'

const PORT = 18790
const req = (headers: Record<string, string>) => new Request(`http://localhost:${PORT}/token`, { headers })

test('loopback peers are 127.0.0.0/8, ::1 and IPv4-mapped loopback', () => {
  for (const a of ['127.0.0.1', '127.1.2.3', '::1', '::ffff:127.0.0.1']) expect(isLoopbackAddress(a)).toBe(true)
  for (const a of ['100.101.102.103', '192.168.1.20', '10.0.0.1', '::ffff:192.168.1.20', 'fe80::1', '', null, undefined])
    expect(isLoopbackAddress(a)).toBe(false)
})

test('local hosts are localhost, 127.0.0.1 and [::1], bare or with this port', () => {
  for (const h of ['localhost', 'LOCALHOST', `localhost:${PORT}`, '127.0.0.1', `127.0.0.1:${PORT}`, '[::1]', `[::1]:${PORT}`])
    expect(isLocalHost(h, PORT)).toBe(true)
  for (const h of ['localhost:1', 'localhost.evil.example', 'my-mac.tailnet.ts.net', 'my-mac.local', '100.101.102.103', '::1', '', null])
    expect(isLocalHost(h, PORT)).toBe(false)
})

test('proxy headers are found whatever their case', () => {
  expect(proxyHeader(new Headers({ 'X-Forwarded-For': '1.2.3.4' }))).toBe('x-forwarded-for')
  expect(proxyHeader(new Headers({ 'Tailscale-User-Login': 'a@b.c' }))).toBe('tailscale-user-login')
  expect(proxyHeader(new Headers({ Forwarded: 'for=1.2.3.4' }))).toBe('forwarded')
  expect(proxyHeader(new Headers({ accept: '*/*', 'user-agent': 'x' }))).toBeNull()
})

test('only a loopback peer with no proxy header and a local Host is this computer', () => {
  expect(notFromThisComputer(req({ host: `localhost:${PORT}` }), '127.0.0.1', PORT)).toBeNull()
  expect(notFromThisComputer(req({ host: `localhost:${PORT}` }), '::1', PORT)).toBeNull()
  expect(notFromThisComputer(req({ host: `localhost:${PORT}` }), '100.101.102.103', PORT)).toBe('peer is not loopback')
  expect(notFromThisComputer(req({ host: `localhost:${PORT}` }), null, PORT)).toBe('peer is not loopback')
  expect(notFromThisComputer(req({ host: `localhost:${PORT}`, 'x-forwarded-for': '100.1.2.3' }), '127.0.0.1', PORT)).toBe(
    'proxy header x-forwarded-for',
  )
  expect(notFromThisComputer(req({ host: 'my-mac.tailnet.ts.net' }), '127.0.0.1', PORT)).toBe('host is not localhost')
})
