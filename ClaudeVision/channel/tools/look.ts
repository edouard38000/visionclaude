// look: Claude Looks through the camera only when it needs to see (ticket #6).
// Returns the newest Frame as MCP image content, the pattern of
// evalstate/mcp-webcam's capture tool (MIT). A Frame Claude already saw is
// never sent again: the answer says so instead.
import { type Detail, type Frame, markSeen, newestFrame, requestFrame, wasSeen } from '../frames'
import { log } from '../log'
import type { Tool, ToolResult } from './tool'

function age(f: Frame): string {
  const s = Math.max(0, Math.round((Date.now() - f.at.getTime()) / 1000))
  return s < 60 ? `${s}s ago` : `${Math.round(s / 60)} min ago`
}

function text(t: string): ToolResult {
  return { content: [{ type: 'text', text: t }] }
}

export const lookTool: Tool = {
  definition: {
    name: 'look',
    description:
      "See what the wearer sees: returns the newest Frame from the glasses or phone camera. Call it whenever the wearer's question needs sight (\"what is this\", \"read this\", \"how do I fix it\"); don't call it for questions that don't. A Frame you already saw is not sent again. Use detail \"high\" only to read small text (labels, prices, part numbers, a screen): it costs more tokens, and on Meta glasses it takes a sharp still photo.",
    inputSchema: {
      type: 'object',
      properties: {
        detail: {
          type: 'string',
          enum: ['normal', 'high'],
          description: 'normal (default) or high, a larger Frame for reading small text',
        },
      },
    },
  },
  async call(args) {
    const detail: Detail = args.detail === 'high' ? 'high' : 'normal'
    const fresh = await requestFrame(detail)
    const frame = fresh ?? newestFrame()
    let note = ''
    if (detail === 'high' && frame && frame.detail !== 'high') {
      note = ' High detail was not available; this is the normal Frame.'
    }
    if (!frame) return text('No Frame yet: the camera has not sent one. Ask the wearer to point the camera.')
    if (wasSeen(frame)) {
      log(`👁 look: no new Frame (${frame.source}, ${age(frame)})`)
      return text(
        `No new Frame since you last saw one: the newest Frame (${frame.source}, taken ${age(frame)}) is the one you already saw. Answer from it, or ask the wearer to move the camera. If it is no longer in your context, Read ${frame.path}.`,
      )
    }
    markSeen(frame)
    log(`👁 look: sent ${frame.detail} Frame from ${frame.source}`)
    return {
      content: [
        { type: 'text', text: `Frame from ${frame.source}, taken ${age(frame)}.${note}` },
        { type: 'image', data: frame.bytes.toString('base64'), mimeType: frame.mimeType },
      ],
    }
  },
}
