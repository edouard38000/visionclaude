// One MCP tool Claude can call: its listing and what a call does.
export type ToolResult = {
  content: Array<{ type: 'text'; text: string }>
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
