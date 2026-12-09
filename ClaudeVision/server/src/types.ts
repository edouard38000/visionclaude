import type Anthropic from "@anthropic-ai/sdk";

// ── Chat API ──

export interface ChatRequest {
  text: string;
  images?: string[]; // base64 JPEG strings
  conversation_id?: string;
}

export interface ToolCallResult {
  name: string;
  result: unknown;
}

export interface ChatResponse {
  text: string;
  tool_calls: ToolCallResult[];
  conversation_id: string;
  /** Which Brain answered. */
  brain: string;
  /** Frames the Brain could not look at (a text-only model); absent when none. */
  frames_skipped?: number;
}

// ── Config API ──

export interface ConfigUpdate {
  /** Switches the answering Brain to one of those /config lists. */
  brain?: string;
  system_prompt?: string;
  model?: string;
  max_tokens?: number;
}

export interface ServerConfig {
  systemPrompt: string;
  model: string;
  maxTokens: number;
}

// ── MCP ──

export interface MCPServerConfig {
  // Local stdio server
  command?: string;
  args?: string[];
  env?: Record<string, string>;
  // Remote HTTP/SSE server
  url?: string;
  headers?: Record<string, string>;
}

export interface MCPConfigFile {
  mcpServers: Record<string, MCPServerConfig>;
}

// Claude Desktop config format
export interface ClaudeDesktopConfig {
  mcpServers?: Record<string, MCPServerConfig>;
}

export interface DiscoveredTool {
  serverName: string;
  name: string;
  description?: string;
  inputSchema: Record<string, unknown>;
}

// ── Conversation ──

export type MessageParam = Anthropic.MessageParam;
export type ContentBlock = Anthropic.ContentBlock;
export type ToolUseBlock = Anthropic.ToolUseBlock;
export type ToolResultBlockParam = Anthropic.ToolResultBlockParam;
export type Tool = Anthropic.Tool;
