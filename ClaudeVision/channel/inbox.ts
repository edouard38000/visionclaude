// The inbox keeps every Frame the phone sent as a file, so that Claude can Read
// one again. After 7 days nothing needs it any more and it is deleted.
import { type Dirent, lstatSync, readdirSync, rmSync } from 'fs'
import { join } from 'path'
import { log } from './log'

const HOUR = 60 * 60_000
const KEEP_MS = 7 * 24 * HOUR
/**
 * The names storeFrame (frames.ts) gives: frame-<when in milliseconds>-<source>[-high].<type>.
 * A picture without "frame-" is from before the channel deleted any. It must
 * never match here: nobody was told that it would go.
 */
const OWN_NAME = /^frame-(\d{13})-(?:iphone|rayban)(?:-high)?\.(?:jpg|png|webp|gif)$/

let cleanedAt = 0

/**
 * Deletes the pictures in `dir` taken more than 7 days ago, at most once an
 * hour. Only plain files under a name of our own: whatever else lies there
 * stays, and no link is followed, not even one in place of `dir`.
 */
export function deleteOldPictures(dir: string): void {
  const now = Date.now()
  if (now - cleanedAt < HOUR) return
  let entries: Dirent[]
  try {
    if (!lstatSync(dir).isDirectory()) return
    entries = readdirSync(dir, { withFileTypes: true })
  } catch {
    return // no picture came yet
  }
  cleanedAt = now
  let deleted = 0
  for (const entry of entries) {
    const name = OWN_NAME.exec(entry.name)
    if (!name || !entry.isFile() || now - Number(name[1]) <= KEEP_MS) continue
    try {
      rmSync(join(dir, entry.name), { force: true })
      deleted++
    } catch (err) {
      log(`could not delete the old picture ${entry.name}: ${err}`)
    }
  }
  if (deleted) log(`pictures older than 7 days deleted from the inbox: ${deleted}`)
}
