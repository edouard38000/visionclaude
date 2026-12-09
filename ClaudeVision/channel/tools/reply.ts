// reply and edit_message: Claude's answers to the phone.
import { copyFileSync, mkdirSync } from 'fs'
import { extname, join } from 'path'
import { logActivity } from '../activity'
import { OUTBOX_DIR } from '../config'
import { log } from '../log'
import { broadcast, nextId } from '../phones'
import { generateTTS } from '../voice'
import type { Tool } from './tool'

export const replyTool: Tool = {
  definition: {
    name: 'reply',
    description:
      'Send a text reply to the VisionClaude iOS app. If ElevenLabs is configured, TTS audio is generated automatically.',
    inputSchema: {
      type: 'object',
      properties: {
        text: { type: 'string', description: 'The reply text' },
        reply_to: { type: 'string', description: 'Message ID to reply to (optional)' },
        files: { type: 'array', items: { type: 'string' }, description: 'File paths to attach' },
      },
      required: ['text'],
    },
  },
  async call(args) {
    const text = args.text as string
    const id = nextId()

    // Generate TTS audio in parallel
    const audioPromise = generateTTS(text)

    // Handle file attachments
    const files = (args.files as string[] | undefined) ?? []
    if (files[0]) {
      mkdirSync(OUTBOX_DIR, { recursive: true })
      const ext = extname(files[0]).toLowerCase()
      const out = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}${ext}`
      copyFileSync(files[0], join(OUTBOX_DIR, out))
    }

    const audioUrl = await audioPromise
    broadcast({ type: 'reply', id, text, audio_url: audioUrl })
    logActivity({ ts: new Date().toISOString(), direction: 'out', source: 'claude', text: text.slice(0, 100) })
    log(`→ reply: ${text.slice(0, 80)}${text.length > 80 ? '...' : ''}`)

    return { content: [{ type: 'text', text: `sent ${id}${audioUrl ? ' (with audio)' : ''}` }] }
  },
}

export const editMessageTool: Tool = {
  definition: {
    name: 'edit_message',
    description: 'Edit a previously sent reply.',
    inputSchema: {
      type: 'object',
      properties: {
        message_id: { type: 'string' },
        text: { type: 'string' },
      },
      required: ['message_id', 'text'],
    },
  },
  async call(args) {
    broadcast({ type: 'reply', id: args.message_id as string, text: args.text as string })
    return { content: [{ type: 'text', text: 'ok' }] }
  },
}
