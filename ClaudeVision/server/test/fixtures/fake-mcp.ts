// A tiny MCP server over stdio for the gateway tests: one `echo` tool that
// answers with the text it was given. No network, no state.
import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import {
  CallToolRequestSchema,
  ListToolsRequestSchema,
} from "@modelcontextprotocol/sdk/types.js";

const server = new Server(
  { name: "fake-mcp", version: "0.0.0" },
  { capabilities: { tools: {} } }
);

server.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [
    {
      name: "echo",
      description: "Echoes the text back.",
      inputSchema: {
        type: "object",
        properties: { text: { type: "string" } },
        required: ["text"],
      },
    },
  ],
}));

server.setRequestHandler(CallToolRequestSchema, async (req) => {
  if (req.params.name !== "echo") throw new Error(`unknown tool ${req.params.name}`);
  const text = String((req.params.arguments ?? {}).text ?? "");
  return { content: [{ type: "text", text: `echoed: ${text}` }] };
});

await server.connect(new StdioServerTransport());
