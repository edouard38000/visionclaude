// The MCP tools the channel offers Claude. A new tool is one more module in
// this folder and one more entry in `tools`.
import type { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js'
import { lookTool } from './look'
import { editMessageTool, replyTool } from './reply'
import type { Tool } from './tool'

const tools: Tool[] = [replyTool, editMessageTool, lookTool]

export function registerTools(mcp: Server) {
  mcp.setRequestHandler(ListToolsRequestSchema, async () => ({
    tools: tools.map(t => t.definition),
  }))

  mcp.setRequestHandler(CallToolRequestSchema, async req => {
    const args = (req.params.arguments ?? {}) as Record<string, unknown>
    const tool = tools.find(t => t.definition.name === req.params.name)
    if (!tool) return { content: [{ type: 'text', text: `unknown: ${req.params.name}` }], isError: true }
    try {
      return await tool.call(args)
    } catch (err) {
      return {
        content: [{ type: 'text', text: `${req.params.name}: ${err instanceof Error ? err.message : err}` }],
        isError: true,
      }
    }
  })
}
