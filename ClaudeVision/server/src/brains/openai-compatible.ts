// The OpenAI-compatible Brain (spec #25, ticket #27): any endpoint that speaks
// the OpenAI Chat Completions API. Frames go as `image_url` data URIs, MCP tools
// as functions. Presets cover OpenAI, Gemini's OpenAI-compatible endpoint,
// Ollama and LM Studio; `openai-compatible` takes any base URL.
//
// Settings (environment, read once at startup):
//   BRAIN            openai | gemini | ollama | lmstudio | openai-compatible
//   BRAIN_MODEL      the model id (required; model names change too often to guess)
//   BRAIN_BASE_URL   overrides the preset's base URL (required for openai-compatible)
//   BRAIN_API_KEY    overrides the preset's key variable (OPENAI_API_KEY, GEMINI_API_KEY)
//   BRAIN_VISION     "false" for a text-only model: Frames are skipped, not sent
//   BRAIN_TOOLS      "false" for a model without function calling: tools are not offered
//   BRAIN_TIMEOUT_MS how long one API call may take (default 120000)
import type { MCPManager } from "../mcp-manager.js";
import type { Brain, BrainCapabilities, BrainReply, Turn, Utterance } from "../brain.js";
import { BrainUnavailableError } from "./errors.js";
import type { ServerConfig, ToolCallResult } from "../types.js";

const MAX_TOOL_ITERATIONS = 10;

export interface OpenAIPreset {
  /** Base URL up to and including the version, e.g. `https://api.openai.com/v1`. */
  baseUrl: string;
  /** The environment variable holding the key, or undefined for a local server. */
  keyVar?: string;
  /** The token-limit field this endpoint expects. */
  maxTokensField: "max_tokens" | "max_completion_tokens";
}

// Base URLs checked in each vendor's docs on 2026-12-09:
// platform.openai.com, ai.google.dev/gemini-api/docs/openai,
// docs.ollama.com/api/openai-compatibility, lmstudio.ai/docs/developer/openai-compat.
export const OPENAI_PRESETS: Record<string, OpenAIPreset> = {
  openai: {
    baseUrl: "https://api.openai.com/v1",
    keyVar: "OPENAI_API_KEY",
    maxTokensField: "max_completion_tokens",
  },
  gemini: {
    baseUrl: "https://generativelanguage.googleapis.com/v1beta/openai",
    keyVar: "GEMINI_API_KEY",
    maxTokensField: "max_tokens",
  },
  ollama: { baseUrl: "http://localhost:11434/v1", maxTokensField: "max_tokens" },
  lmstudio: { baseUrl: "http://localhost:1234/v1", maxTokensField: "max_tokens" },
  "openai-compatible": { baseUrl: "", maxTokensField: "max_tokens" },
};

export interface OpenAIBrainSettings {
  name: string;
  baseUrl: string;
  apiKey?: string;
  maxTokensField: OpenAIPreset["maxTokensField"];
  capabilities: BrainCapabilities;
  timeoutMs: number;
}

function flag(value: string | undefined): boolean {
  return !["false", "0", "no", "off"].includes((value ?? "").trim().toLowerCase());
}

/** The settings for preset `name`, from `env`; throws on a missing required one. */
export function openAISettings(
  name: string,
  env: Record<string, string | undefined>
): OpenAIBrainSettings {
  const preset = OPENAI_PRESETS[name];
  if (!preset) throw new Error(`No OpenAI-compatible preset "${name}"`);
  const baseUrl = (env.BRAIN_BASE_URL || preset.baseUrl).replace(/\/+$/, "");
  if (!baseUrl) throw new Error(`BRAIN=${name} needs BRAIN_BASE_URL`);
  if (!env.BRAIN_MODEL) throw new Error(`BRAIN=${name} needs BRAIN_MODEL`);
  const apiKey = env.BRAIN_API_KEY || (preset.keyVar ? env[preset.keyVar] : undefined);
  if (preset.keyVar && !apiKey) {
    throw new Error(`BRAIN=${name} needs ${preset.keyVar} (or BRAIN_API_KEY)`);
  }
  const timeout = Number(env.BRAIN_TIMEOUT_MS);
  return {
    name,
    baseUrl,
    apiKey,
    maxTokensField: preset.maxTokensField,
    capabilities: { vision: flag(env.BRAIN_VISION), tools: flag(env.BRAIN_TOOLS) },
    timeoutMs: Number.isFinite(timeout) && timeout > 0 ? timeout : 120_000,
  };
}

type Json = Record<string, any>;

interface ToolCall {
  id: string;
  type: "function";
  function: { name: string; arguments: string };
}

const NO_VISION_NOTE = "(The user sent a picture, but this model cannot see pictures.)";

export class OpenAICompatibleBrain implements Brain {
  readonly name: string;
  readonly capabilities: BrainCapabilities;

  constructor(
    private mcpManager: MCPManager,
    private config: ServerConfig,
    private settings: OpenAIBrainSettings
  ) {
    this.name = settings.name;
    this.capabilities = settings.capabilities;
  }

  private userMessage(text: string, frames: readonly string[]): Json {
    if (!this.capabilities.vision || frames.length === 0) {
      const skipped = !this.capabilities.vision && frames.length > 0;
      return { role: "user", content: text || (skipped ? NO_VISION_NOTE : "") };
    }
    const content: Json[] = frames.map((data) => ({
      type: "image_url",
      image_url: { url: `data:image/jpeg;base64,${data}` },
    }));
    if (text) content.push({ type: "text", text });
    return { role: "user", content };
  }

  private tools(): Json[] {
    if (!this.capabilities.tools) return [];
    return this.mcpManager.getToolsForClaude().map((tool) => ({
      type: "function",
      function: {
        name: tool.name,
        description: tool.description,
        parameters: tool.input_schema,
      },
    }));
  }

  private async complete(messages: Json[], tools: Json[]): Promise<Json> {
    const headers: Record<string, string> = { "content-type": "application/json" };
    if (this.settings.apiKey) headers.authorization = `Bearer ${this.settings.apiKey}`;
    const body: Json = {
      model: this.config.model,
      messages,
      [this.settings.maxTokensField]: this.config.maxTokens,
      ...(tools.length > 0 ? { tools } : {}),
    };
    let res: Response;
    try {
      res = await fetch(`${this.settings.baseUrl}/chat/completions`, {
        method: "POST",
        headers,
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(this.settings.timeoutMs),
      });
    } catch (err) {
      const why = err instanceof Error ? err.message : String(err);
      throw new BrainUnavailableError(this.name, `cannot reach ${this.settings.baseUrl}: ${why}`);
    }
    if (!res.ok) {
      const detail = (await res.text().catch(() => "")).slice(0, 300);
      throw new BrainUnavailableError(this.name, `HTTP ${res.status}: ${detail}`, res.status);
    }
    const json = (await res.json().catch(() => null)) as Json | null;
    const message = json?.choices?.[0]?.message;
    if (!message) throw new BrainUnavailableError(this.name, "reply had no message");
    return message;
  }

  async reply(utterance: Utterance, history: readonly Turn[]): Promise<BrainReply> {
    const framesSkipped = this.capabilities.vision ? 0 : utterance.frames.length;
    let messages: Json[] = [
      { role: "system", content: this.config.systemPrompt },
      ...history.map((turn) =>
        turn.role === "user"
          ? this.userMessage(turn.text, turn.frames)
          : { role: "assistant", content: turn.text }
      ),
      this.userMessage(utterance.text, utterance.frames),
    ];
    const tools = this.tools();
    const toolCalls: ToolCallResult[] = [];

    for (let i = 0; i < MAX_TOOL_ITERATIONS; i++) {
      const message = await this.complete(messages, tools);
      const calls: ToolCall[] = Array.isArray(message.tool_calls) ? message.tool_calls : [];
      if (calls.length === 0) {
        return { text: typeof message.content === "string" ? message.content : "", toolCalls, framesSkipped };
      }

      const results: Json[] = [];
      for (const call of calls) {
        const name = call.function?.name;
        console.log(`[${this.name}] Tool call: ${name}`);
        let result: unknown;
        try {
          const args = call.function.arguments ? JSON.parse(call.function.arguments) : {};
          result = await this.mcpManager.invokeTool(name, args);
        } catch (err) {
          const error = err instanceof Error ? err.message : "Unknown error";
          console.error(`[${this.name}] Tool error (${name}):`, error);
          result = { error };
        }
        toolCalls.push({ name, result });
        results.push({ role: "tool", tool_call_id: call.id, content: JSON.stringify(result) });
      }
      messages = [
        ...messages,
        { role: "assistant", content: message.content ?? null, tool_calls: calls },
        ...results,
      ];
    }

    return {
      text: "I attempted to use several tools but reached the maximum number of iterations. Please try again with a simpler request.",
      toolCalls,
      framesSkipped,
    };
  }
}
