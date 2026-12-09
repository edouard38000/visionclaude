// A Brain answers an Utterance (spec #25, ticket #26). The gateway owns the
// conversation (ids, history, which Frames were already sent); a Brain only
// turns one Utterance plus that history into reply text, running any tool
// calls through the MCP manager. Adapters: Anthropic, and any OpenAI-compatible
// endpoint (OpenAI, Gemini, Ollama, LM Studio); subscription CLIs plug in here.
import type { MCPManager } from "./mcp-manager.js";
import type { ServerConfig, ToolCallResult } from "./types.js";
import { AnthropicBrain } from "./brains/anthropic.js";
import {
  OPENAI_PRESETS,
  OpenAICompatibleBrain,
  openAISettings,
} from "./brains/openai-compatible.js";

/** What the user said (and saw) in one turn. */
export interface Utterance {
  /** May be empty when only Frames were sent. */
  text: string;
  /** New Frames for this turn, base64 JPEG. Frames already sent are not repeated. */
  frames: string[];
  conversationId: string;
}

/** One earlier turn of a conversation, in no provider's format. */
export type Turn =
  | { role: "user"; text: string; frames: string[] }
  | { role: "assistant"; text: string };

export interface BrainReply {
  text: string;
  toolCalls: ToolCallResult[];
  /** Frames this Brain could not look at (a text-only model); 0 or absent when none. */
  framesSkipped?: number;
}

export { BrainUnavailableError } from "./brains/errors.js";

export interface BrainCapabilities {
  /** Accepts Frames (images). */
  vision: boolean;
  /** Can call the MCP manager's tools. */
  tools: boolean;
}

export interface Brain {
  readonly name: string;
  readonly capabilities: BrainCapabilities;
  /** Answers `utterance`, given the earlier turns of its conversation. */
  reply(utterance: Utterance, history: readonly Turn[]): Promise<BrainReply>;
}

export interface BrainDeps {
  mcpManager: MCPManager;
  /** Shared, live settings: /config changes are seen on the next reply. */
  config: ServerConfig;
  /** Where adapter settings are read from; defaults to process.env. */
  env?: Record<string, string | undefined>;
}

const BRAINS: Record<string, (deps: BrainDeps) => Brain> = {
  anthropic: (deps) => new AnthropicBrain(deps.mcpManager, deps.config),
  ...Object.fromEntries(
    Object.keys(OPENAI_PRESETS).map((preset) => [
      preset,
      (deps: BrainDeps) =>
        new OpenAICompatibleBrain(
          deps.mcpManager,
          deps.config,
          openAISettings(preset, deps.env ?? process.env)
        ),
    ])
  ),
};

/** The names BRAIN accepts. */
export const BRAIN_NAMES = Object.keys(BRAINS);

export const DEFAULT_BRAIN = "anthropic";

/** The Brain named `name` (the `BRAIN` setting); throws on an unknown name. */
export function createBrain(name: string | undefined, deps: BrainDeps): Brain {
  const key = (name || DEFAULT_BRAIN).trim().toLowerCase();
  const make = BRAINS[key];
  if (!make) {
    throw new Error(
      `Unknown BRAIN "${name}". Known Brains: ${Object.keys(BRAINS).join(", ")}`
    );
  }
  return make(deps);
}
