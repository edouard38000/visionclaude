// One MCP tool Claude can call: its listing and what a call does.
export type ToolContent =
  | { type: 'text'; text: string }
  | { type: 'image'; data: string; mimeType: string } // base64

export type ToolResult = {
  content: ToolContent[]
  isError?: boolean
}

export type Tool = {
  definition: {
    name: string
    description: string
    inputSchema: { type: 'object'; properties: Record<string, unknown>; required?: string[] }
  }
  call(args: Record<string, unknown>): Promise<ToolResult>
}
