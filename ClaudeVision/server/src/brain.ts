// A Brain answers an Utterance (spec #25, ticket #26). The gateway owns the
// conversation (ids, history, which Frames were already sent); a Brain only
// turns one Utterance plus that history into reply text, running any tool
// calls through the MCP manager. Adapters: Anthropic, and any OpenAI-compatible
// endpoint (OpenAI, Gemini, Ollama, LM Studio), and the Codex and Gemini CLIs.
import type { MCPManager } from "./mcp-manager.js";
import type { ServerConfig, ToolCallResult } from "./types.js";
import { AnthropicBrain } from "./brains/anthropic.js";
import {
  OPENAI_PRESETS,
  OpenAICompatibleBrain,
  openAISettings,
} from "./brains/openai-compatible.js";
import { CLI_FLAVOURS, CliBrain, cliSettings } from "./brains/cli.js";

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
  ...Object.fromEntries(
    Object.keys(CLI_FLAVOURS).map((name) => [
      name,
      (deps: BrainDeps) =>
        new CliBrain(name, deps.mcpManager, deps.config, cliSettings(name, deps.env ?? process.env)),
    ])
  ),
};

/** The names BRAIN accepts. */
export const BRAIN_NAMES = Object.keys(BRAINS);

export const DEFAULT_BRAIN = "anthropic";
export const DEFAULT_CLAUDE_MODEL = "claude-sonnet-4-20250514";

function key(name: string | undefined): string {
  return (name || DEFAULT_BRAIN).trim().toLowerCase();
}

/** The Brain named `name` (the `BRAIN` setting); throws on an unknown name. */
export function createBrain(name: string | undefined, deps: BrainDeps): Brain {
  const make = BRAINS[key(name)];
  if (!make) {
    throw new Error(
      `Unknown BRAIN "${name}". Known Brains: ${Object.keys(BRAINS).join(", ")}`
    );
  }
  return make(deps);
}

// ── Several Brains offered at once (ticket #30) ──
// BRAIN is the one that answers first. BRAIN_CHOICES (comma list) adds others the
// app may switch to or fall back on. A Brain other than BRAIN reads its own
// settings with its name as prefix (OLLAMA_MODEL, GEMINI_API_KEY, LMSTUDIO_BASE_URL,
// OPENAI_COMPATIBLE_VISION...); BRAIN_* settings belong to BRAIN alone.

const SETTING_SUFFIXES = ["MODEL", "BASE_URL", "API_KEY", "VISION", "TOOLS", "TIMEOUT_MS", "COMMAND"];

/** The environment Brain `name` reads its BRAIN_* settings from. */
export function brainEnv(
  name: string,
  env: Record<string, string | undefined>,
  primary: boolean
): Record<string, string | undefined> {
  const out: Record<string, string | undefined> = { ...env };
  const prefix = name.toUpperCase().replace(/[^A-Z0-9]+/g, "_");
  for (const suffix of SETTING_SUFFIXES) {
    const own = env[`${prefix}_${suffix}`];
    if (!primary) out[`BRAIN_${suffix}`] = own;
    else if (!out[`BRAIN_${suffix}`] && own) out[`BRAIN_${suffix}`] = own;
  }
  return out;
}

/** What the app is told about one offered Brain. */
export interface BrainInfo extends BrainCapabilities {
  name: string;
  /** Runs on this computer (works without internet). */
  local: boolean;
}

interface Offered {
  brain: Brain;
  model: string;
  local: boolean;
}

function isLocalUrl(url: string): boolean {
  try {
    const host = new URL(url).hostname;
    return ["localhost", "127.0.0.1", "::1", "[::1]"].includes(host) || host.endsWith(".local");
  } catch {
    return false;
  }
}

/** The Brains this gateway offers, and the one answering now. */
export class BrainSet {
  private active: string;

  constructor(
    private offered: Map<string, Offered>,
    first: string,
    private config: ServerConfig
  ) {
    if (!offered.has(first)) throw new Error(`BrainSet: "${first}" is not offered`);
    this.active = first;
  }

  get current(): Brain {
    return this.offered.get(this.active)!.brain;
  }

  list(): BrainInfo[] {
    return [...this.offered.entries()].map(([name, o]) => ({
      name,
      vision: o.brain.capabilities.vision,
      tools: o.brain.capabilities.tools,
      local: o.local,
    }));
  }

  /** Offers `brain` from now on (replacing one of the same name), e.g. the
   * Ollama Brain the app's onboarding just set up (#35). */
  offer(name: string, brain: Brain, model: string, local: boolean): void {
    const k = key(name);
    this.offered.set(k, { brain, model, local });
    if (k === this.active) this.config.model = model;
  }

  /** Makes `name` answer from the next reply on, with its own model. */
  use(name: string): void {
    const k = key(name);
    const o = this.offered.get(k);
    if (!o) {
      throw new Error(`Brain "${name}" is not offered. Offered: ${[...this.offered.keys()].join(", ")}`);
    }
    if (k !== this.active) this.config.model = o.model;
    this.active = k;
  }
}

/**
 * The Brains named by BRAIN and BRAIN_CHOICES. BRAIN must be complete (startup
 * fails otherwise); a choice whose settings are missing is left out with a warning.
 */
export function createBrainSet(deps: BrainDeps): BrainSet {
  const env = deps.env ?? process.env;
  const first = key(env.BRAIN);
  const names = [first, ...(env.BRAIN_CHOICES ?? "").split(",").map((n: string) => n.trim().toLowerCase()).filter(Boolean)];
  const offered = new Map<string, Offered>();
  for (const name of names) {
    if (offered.has(name)) continue;
    const primary = name === first;
    try {
      const own = brainEnv(name, env, primary);
      const brain = createBrain(name, { ...deps, env: own });
      const preset = OPENAI_PRESETS[name];
      // A CLI Brain's model may be empty: the CLI then uses its own default.
      const ownModel = preset ? own.BRAIN_MODEL! : CLI_FLAVOURS[name] ? own.BRAIN_MODEL || "" : undefined;
      // BRAIN may take its model from its own prefix (OLLAMA_MODEL) too.
      if (primary && ownModel !== undefined) deps.config.model = ownModel;
      // BRAIN starts on config.model; another Brain on its own model.
      const model = primary
        ? deps.config.model
        : ownModel ?? (env.CLAUDE_MODEL || DEFAULT_CLAUDE_MODEL);
      const local = preset ? isLocalUrl(own.BRAIN_BASE_URL || preset.baseUrl) : false;
      offered.set(name, { brain, model, local });
    } catch (err) {
      if (primary) throw err;
      console.warn(`[Brains] ${name} left out: ${err instanceof Error ? err.message : err}`);
    }
  }
  return new BrainSet(offered, first, deps.config);
}
