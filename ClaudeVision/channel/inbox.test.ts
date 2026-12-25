// Which files the channel may delete from the inbox, and when. Every test works
// in a temp folder: deleteOldPictures only ever knows the folder it is given.
import { afterAll, afterEach, beforeEach, expect, setSystemTime, test } from 'bun:test'
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { deleteOldPictures } from './inbox'

const HOUR = 60 * 60_000
const DAY = 24 * HOUR

let root: string
let inbox: string
/** Each test plays on a later day than the one before, so that its cleaning is due. */
let today = Date.UTC(2027, 0, 1)

beforeEach(() => {
  today += DAY
  setSystemTime(today)
  root = mkdtempSync(join(tmpdir(), 'visionclaude-inbox-'))
  inbox = join(root, 'inbox')
  mkdirSync(inbox)
})
afterEach(() => rmSync(root, { recursive: true, force: true }))
afterAll(() => setSystemTime())

function put(...names: string[]) {
  for (const name of names) writeFileSync(join(inbox, name), 'picture')
}

test('deletes the pictures older than 7 days, whatever took them', () => {
  const old = today - 7 * DAY - 1
  put(`frame-${old}-iphone.jpg`, `frame-${old}-rayban.jpg`, `frame-${old}-rayban-high.jpg`)
  put(`frame-${old}-iphone.png`, `frame-${old}-iphone.webp`, `frame-${old}-iphone.gif`)
  const recent = [`frame-${today - 7 * DAY}-iphone.jpg`, `frame-${today}-rayban.jpg`]
  put(...recent)
  deleteOldPictures(inbox)
  expect(readdirSync(inbox).sort()).toEqual(recent)
})

test('never deletes a picture from before this version, however old it is', () => {
  // Until then the channel named them without "frame-".
  const before = [`${today - 400 * DAY}-iphone.jpg`, `${today - 8 * DAY}-rayban-high.jpg`]
  put(...before)
  deleteOldPictures(inbox)
  expect(readdirSync(inbox).sort()).toEqual(before)
})

test('leaves every file the channel did not name itself', () => {
  const old = today - 30 * DAY
  const foreign = [
    'holiday.jpg',
    '2019-garden.jpg',
    `frame-${old}-garden.jpg`,
    `frame-${old}-iphone.jpg.bak`,
    `frame-${old}-iphone.mov`,
    `frame-${old}-iphone copy.jpg`,
    `copy-of-frame-${old}-iphone.jpg`,
  ]
  put(...foreign)
  deleteOldPictures(inbox)
  expect(readdirSync(inbox).sort()).toEqual(foreign.sort())
})

test('leaves links, what they lead to, and folders, even under a name of its own', () => {
  const old = today - 30 * DAY
  const outside = join(root, 'kept.jpg')
  writeFileSync(outside, 'picture')
  symlinkSync(outside, join(inbox, `frame-${old}-iphone.jpg`))
  mkdirSync(join(inbox, `frame-${old}-rayban.jpg`))
  deleteOldPictures(inbox)
  expect(readdirSync(inbox).sort()).toEqual([`frame-${old}-iphone.jpg`, `frame-${old}-rayban.jpg`])
  expect(existsSync(outside)).toBe(true)
})

test('an inbox that is itself a link is left alone', () => {
  const name = `frame-${today - 30 * DAY}-iphone.jpg`
  put(name)
  const link = join(root, 'linked-inbox')
  symlinkSync(inbox, link)
  deleteOldPictures(link)
  expect(readdirSync(inbox)).toEqual([name])
})

test('no inbox yet is no error', () => {
  expect(() => deleteOldPictures(join(root, 'none'))).not.toThrow()
})

test('cleans at most once an hour, and again after it', () => {
  const old = (minutes: number) => `frame-${today - 30 * DAY + minutes}-iphone.jpg`
  put(old(0))
  deleteOldPictures(inbox)
  expect(readdirSync(inbox)).toEqual([])

  put(old(59))
  setSystemTime(today + HOUR - 1)
  deleteOldPictures(inbox)
  expect(readdirSync(inbox)).toEqual([old(59)])

  setSystemTime(today + HOUR)
  deleteOldPictures(inbox)
  expect(readdirSync(inbox)).toEqual([])
})
