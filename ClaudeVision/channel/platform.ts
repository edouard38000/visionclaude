// Calls that depend on the computer's OS. Everything that spawns `open`,
// `osascript` or another OS tool lives here, guarded by platform, so the
// channel server runs on Windows and Linux as well as macOS (spec #2, #11).
//
// The browser fix is ported from the Quentin1312 and giovan-o forks of
// mrdulasolutions/visionclaude (`cmd /c start` on Windows, `xdg-open` on
// Linux, never crash when the opener is missing).

/** The subset of Bun.spawn this module uses, injectable for tests. */
export type Spawn = (
  cmd: string[],
  opts: { stdout: 'ignore' | 'pipe'; stderr: 'ignore' | 'pipe' },
) => { exited: Promise<number>; stderr?: ReadableStream<Uint8Array> | number | null }

export type IMessageResult =
  | { ok: true }
  | { ok: false; error: string; unsupported?: true }

export interface PlatformCalls {
  /** Opens `url` in the default browser. Never throws. */
  openInBrowser(url: string): void
  /** Sends an iMessage through Messages.app (macOS only). `recipient` is a phone number or an Apple ID email. */
  sendIMessage(recipient: string, message: string): Promise<IMessageResult>
}

/** The command that opens `url` in the default browser on `platform`. */
export function browserCommand(platform: NodeJS.Platform, url: string): string[] {
  if (platform === 'darwin') return ['open', url]
  // `start` is a cmd built-in; the empty "" is the window title it would
  // otherwise take from a quoted URL.
  // cmd also parses `&`, `|`, `^` in the URL: fine for the localhost dashboard
  // URL this is used for, but escape them before passing anything else.
  if (platform === 'win32') return ['cmd', '/c', 'start', '', url]
  return ['xdg-open', url]
}

export function createPlatform(
  platform: NodeJS.Platform = process.platform,
  spawn: Spawn = (cmd, opts) => Bun.spawn(cmd, opts),
): PlatformCalls {
  return {
    openInBrowser(url) {
      try {
        spawn(browserCommand(platform, url), { stdout: 'ignore', stderr: 'ignore' })
      } catch {
        // No opener on this machine (headless Linux, say): the dashboard URL is in the log.
      }
    },

    async sendIMessage(recipient, message) {
      if (platform !== 'darwin') {
        return { ok: false, error: 'iMessage needs macOS (Messages.app)', unsupported: true }
      }
      const esc = (s: string) => s.replace(/\\/g, '\\\\').replace(/"/g, '\\"') // escape for AppleScript
      const script = `
          tell application "Messages"
            set targetService to 1st service whose service type = iMessage
            set targetBuddy to buddy "${esc(recipient)}" of targetService
            send "${esc(message)}" to targetBuddy
          end tell
        `
      let proc: ReturnType<Spawn>
      try {
        proc = spawn(['osascript', '-e', script], { stderr: 'pipe', stdout: 'pipe' })
      } catch (e) {
        return { ok: false, error: String(e) }
      }
      const exitCode = await proc.exited
      if (exitCode === 0) return { ok: true }
      const stderr =
        proc.stderr instanceof ReadableStream ? await new Response(proc.stderr).text() : ''
      return { ok: false, error: stderr.trim() || 'AppleScript failed' }
    },
  }
}

const calls = createPlatform()
export const openInBrowser = calls.openInBrowser
export const sendIMessage = calls.sendIMessage
