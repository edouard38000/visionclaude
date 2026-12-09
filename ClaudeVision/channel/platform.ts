// Calls that only work on macOS (`open`, `osascript`). Windows support
// (spec #2) guards them here.

/** Opens `url` in the default browser. */
export function openInBrowser(url: string) {
  Bun.spawn(['open', url], { stdout: 'ignore', stderr: 'ignore' })
}

/** Sends an iMessage through Messages.app. `recipient` is a phone number or an Apple ID email. */
export async function sendIMessage(
  recipient: string,
  message: string,
): Promise<{ ok: true } | { ok: false; error: string }> {
  const msg = message.replace(/\\/g, '\\\\').replace(/"/g, '\\"') // escape for AppleScript
  const script = `
          tell application "Messages"
            set targetService to 1st service whose service type = iMessage
            set targetBuddy to buddy "${recipient}" of targetService
            send "${msg}" to targetBuddy
          end tell
        `
  const proc = Bun.spawn(['osascript', '-e', script], { stderr: 'pipe', stdout: 'pipe' })
  const exitCode = await proc.exited
  if (exitCode === 0) return { ok: true }
  const stderr = await new Response(proc.stderr).text()
  return { ok: false, error: stderr.trim() || 'AppleScript failed' }
}
