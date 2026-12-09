// The Anthropic Brain: the Messages API with vision and an MCP tool loop.
// Reads ANTHROPIC_API_KEY (and ANTHROPIC_BASE_URL, if set) from the environment.
import Anthropic from "@anthropic-ai/sdk";
import type { MCPManager } from "../mcp-manager.js";
import type { Brain, BrainReply, Turn, Utterance } from "../brain.js";
import type {
  MessageParam,
  ToolUseBlock,
  ToolResultBlockParam,
  ServerConfig,
  ToolCallResult,
} from "../types.js";

const MAX_TOOL_ITERATIONS = 10;

function userContent(text: string, frames: readonly string[]): Anthropic.ContentBlockParam[] {
  const content: Anthropic.ContentBlockParam[] = frames.map((data) => ({
    type: "image",
    source: { type: "base64", media_type: "image/jpeg", data },
  }));
  if (text) content.push({ type: "text", text });
  return content;
}

function toMessage(turn: Turn): MessageParam {
  return turn.role === "user"
    ? { role: "user", content: userContent(turn.text, turn.frames) }
    : { role: "assistant", content: turn.text };
}

export class AnthropicBrain implements Brain {
  readonly name = "anthropic";
  readonly capabilities = { vision: true, tools: true };
  private anthropic = new Anthropic();

  constructor(
    private mcpManager: MCPManager,
    private config: ServerConfig
  ) {}

  async reply(utterance: Utterance, history: readonly Turn[]): Promise<BrainReply> {
    const messages: MessageParam[] = [
      ...history.map(toMessage),
      { role: "user", content: userContent(utterance.text, utterance.frames) },
    ];

    const tools = this.mcpManager.getToolsForClaude();

    // Tool use loop
    const allToolCalls: ToolCallResult[] = [];
    let currentMessages = messages;

    for (let iteration = 0; iteration < MAX_TOOL_ITERATIONS; iteration++) {
      const response = await this.anthropic.messages.create({
        model: this.config.model,
        max_tokens: this.config.maxTokens,
        system: this.config.systemPrompt,
        messages: currentMessages,
        ...(tools.length > 0 ? { tools } : {}),
      });

      const toolUseBlocks = response.content.filter(
        (block): block is ToolUseBlock => block.type === "tool_use"
      );

      if (toolUseBlocks.length === 0 || response.stop_reason === "end_turn") {
        const text = response.content
          .filter((block) => block.type === "text")
          .map((block) => (block as Anthropic.TextBlock).text)
          .join("\n");
        return { text, toolCalls: allToolCalls };
      }

      const assistantMessage: MessageParam = {
        role: "assistant",
        content: response.content,
      };

      const toolResults: ToolResultBlockParam[] = [];

      for (const toolUse of toolUseBlocks) {
        console.log(`[Claude] Tool call: ${toolUse.name}`);
        try {
          const result = await this.mcpManager.invokeTool(
            toolUse.name,
            toolUse.input as Record<string, unknown>
          );
          allToolCalls.push({ name: toolUse.name, result });
          toolResults.push({
            type: "tool_result",
            tool_use_id: toolUse.id,
            content: JSON.stringify(result),
          });
        } catch (err) {
          const errorMsg = err instanceof Error ? err.message : "Unknown error";
          console.error(`[Claude] Tool error (${toolUse.name}):`, errorMsg);
          allToolCalls.push({ name: toolUse.name, result: { error: errorMsg } });
          toolResults.push({
            type: "tool_result",
            tool_use_id: toolUse.id,
            content: JSON.stringify({ error: errorMsg }),
            is_error: true,
          });
        }
      }

      currentMessages = [
        ...currentMessages,
        assistantMessage,
        { role: "user", content: toolResults },
      ];
    }

    return {
      text: "I attempted to use several tools but reached the maximum number of iterations. Please try again with a simpler request.",
      toolCalls: allToolCalls,
    };
  }
}
