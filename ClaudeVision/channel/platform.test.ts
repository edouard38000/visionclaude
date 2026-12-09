// Platform guards (#11): macOS-only calls never run on other platforms.
// The platform and the spawner are injected; no real process is started.
import { expect, test } from 'bun:test'
import { browserCommand, createPlatform, type Spawn } from './platform'

function recordingSpawn(exitCode = 0) {
  const calls: string[][] = []
  const spawn: Spawn = cmd => {
    calls.push(cmd)
    return { exited: Promise.resolve(exitCode), stderr: new Response('boom').body }
  }
  return { calls, spawn }
}

test('browser opener matches the platform', () => {
  const url = 'http://localhost:18790'
  expect(browserCommand('darwin', url)).toEqual(['open', url])
  expect(browserCommand('win32', url)).toEqual(['cmd', '/c', 'start', '', url])
  expect(browserCommand('linux', url)).toEqual(['xdg-open', url])
})

test('openInBrowser never runs `open` off macOS', () => {
  for (const platform of ['win32', 'linux'] as const) {
    const { calls, spawn } = recordingSpawn()
    createPlatform(platform, spawn).openInBrowser('http://localhost:1')
    expect(calls).toHaveLength(1)
    expect(calls[0][0]).not.toBe('open')
  }
})

test('openInBrowser does not throw when the opener is missing', () => {
  const spawn: Spawn = () => {
    throw new Error('ENOENT xdg-open')
  }
  expect(() => createPlatform('linux', spawn).openInBrowser('http://localhost:1')).not.toThrow()
})

test('sendIMessage never runs osascript off macOS', async () => {
  for (const platform of ['win32', 'linux'] as const) {
    const { calls, spawn } = recordingSpawn()
    const sent = await createPlatform(platform, spawn).sendIMessage('+15550000000', 'hi')
    expect(sent).toMatchObject({ ok: false, unsupported: true })
    expect(calls).toHaveLength(0)
  }
})

test('sendIMessage runs osascript on macOS, escaping quotes', async () => {
  const { calls, spawn } = recordingSpawn(0)
  const sent = await createPlatform('darwin', spawn).sendIMessage('me@example.com', 'say "hi"')
  expect(sent).toEqual({ ok: true })
  expect(calls).toHaveLength(1)
  expect(calls[0].slice(0, 2)).toEqual(['osascript', '-e'])
  expect(calls[0][2]).toContain('send "say \\"hi\\"" to targetBuddy')
})

test('sendIMessage reports osascript failure on macOS', async () => {
  const { spawn } = recordingSpawn(1)
  const sent = await createPlatform('darwin', spawn).sendIMessage('me@example.com', 'hi')
  expect(sent).toEqual({ ok: false, error: 'boom' })
})
