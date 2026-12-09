// The MCP channel to Claude Code: the server, its instructions and tools, and
// delivery of the phone's messages as channel notifications.
import { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { PORT } from './config'
import { log } from './log'
import { registerTools } from './tools'

export type Source = 'iphone' | 'rayban'

export const mcp = new Server(
  { name: 'visionclaude', version: '1.0.0' },
  {
    capabilities: {
      tools: {},
      experimental: { 'claude/channel': {} },
    },
    instructions: [
      'VisionClaude bridges an iOS app with camera, voice, and Meta Ray-Ban glasses.',
      '',
      'Messages arrive as <channel source="visionclaude" ...>.',
      'If the tag has a file_path attribute, Read that file — it is an image from the phone camera or glasses.',
      '',
      'IMPORTANT VISION INSTRUCTIONS:',
      '- When an image is attached, ALWAYS describe what you see with high specificity.',
      '- Read all visible text exactly (signs, screens, labels, brands, prices).',
      '- Use proper nouns: "silver MacBook Pro" not "a laptop", "iPhone 15 Pro" not "a phone".',
      '- Note spatial relationships: "to the left of", "behind the", "on top of".',
      '- Be conversational — the user is wearing glasses or holding a phone, speak naturally.',
      '',
      'Reply ONLY through the reply tool — your transcript output never reaches the iOS app.',
      'Keep replies concise (1-3 sentences) for voice responses unless asked for detail.',
      `The iOS app connects via WebSocket at ws://localhost:${PORT}/ws.`,
    ].join('\n'),
  },
)

registerTools(mcp)

/** Delivers a message from the phone to Claude. */
export function deliver(id: string, text: string, source: Source, image?: { path: string; name: string }): void {
  void mcp.notification({
    method: 'notifications/claude/channel',
    params: {
      content: text || (image ? `(image from ${source})` : '(empty)'),
      meta: {
        chat_id: source,
        message_id: id,
        user: 'phone',
        source,
        ts: new Date().toISOString(),
        ...(image ? { file_path: image.path } : {}),
      },
    },
  })
  log(`← ${source}: ${text.slice(0, 60)}${image ? ` [+image: ${image.name}]` : ''}`)
}
