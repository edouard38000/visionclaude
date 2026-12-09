export function log(msg: string) {
  process.stderr.write(`[visionclaude] ${msg}\n`)
}
