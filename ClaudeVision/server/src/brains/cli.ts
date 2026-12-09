// Subscription CLI Brains (spec #25, ticket #28): the Codex CLI (a ChatGPT plan)
// and the Gemini CLI (a Google AI plan) answer through the user's own sign-in,
// so the gateway holds no API key. One headless CLI run per Utterance; the
// CLI's own session is resumed on the next Utterance of the same conversation,
// so the CLI keeps the history. Frames go as temp JPEG files, and the gateway's
// MCP servers are registered for each run, so the CLI can call the same tools.
//
// Flags checked on 2026-12-09 against the CLIs' docs and source
// (openai/codex codex-rs/exec/src/cli.rs and exec_events.rs;
// google-gemini/gemini-cli docs/cli/headless.md and packages/core/src/output/types.ts):
//   codex exec --json --skip-git-repo-check [-m M] [-c k=v]... [-i F]... -
//   codex exec --json --skip-git-repo-check ... resume <THREAD_ID> [-i F]... -
//     JSONL: thread.started{thread_id}, item.completed{item:{type:"agent_message",text}},
//     item.completed{item:{type:"mcp_tool_call",tool,result,error}}, turn.failed{error:{message}}, error{message}
//   gemini --output-format stream-json --skip-trust [-m M] [--resume <SESSION_ID>]   (prompt on stdin, Frames as @frames/x.jpg)
//     JSONL: init{session_id}, message{role,content,delta}, tool_use{tool_name,tool_id},
//     tool_result{tool_id,output,error}, error{severity,message}, result{status,error}
//
// Settings (BRAIN_* for BRAIN, CODEX_* / GEMINI_CLI_* for a BRAIN_CHOICES entry):
//   BRAIN_MODEL       the CLI's model; empty = the CLI's own default
//   BRAIN_COMMAND     the executable (default `codex` / `gemini`, found on PATH)
//   BRAIN_TOOLS       "false": the gateway's MCP servers are not registered
//   BRAIN_TIMEOUT_MS  how long one run may take (default 180000)
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { MCPManager } from "../mcp-manager.js";
import type { Brain, BrainCapabilities, BrainReply, Turn, Utterance } from "../brain.js";
import { BrainUnavailableError } from "./errors.js";
import type { MCPServerConfig, ServerConfig, ToolCallResult } from "../types.js";

export interface CliBrainSettings {
  command: string;
  model: string;
  tools: boolean;
  timeoutMs: number;
}

type Json = Record<string, any>;

/** What one CLI run gave back. */
interface RunResult {
  text: string;
  sessionId?: string;
  toolCalls: ToolCallResult[];
  /** Set when the CLI reported a failure in its own output. */
  error?: string;
}

interface CliFlavour {
  name: string;
  defaultCommand: string;
  signIn: string;
  /** The arguments for one run; the prompt goes on stdin. */
  args(o: { model: string; sessionId?: string; frames: string[]; mcp: Record<string, MCPServerConfig> }): string[];
  /** How a Frame file in the workspace is shown to the CLI in the prompt (or "" when passed as an argument). */
  frameRef(relPath: string): string;
  /** Writes per-run config files into the workspace (Gemini's MCP servers). */
  prepare?(workspace: string, mcp: Record<string, MCPServerConfig>): void;
  parse(lines: Json[]): RunResult;
}

function flag(value: string | undefined): boolean {
  return !["false", "0", "no", "off"].includes((value ?? "").trim().toLowerCase());
}

/** A TOML value for `codex -c key=value` (JSON strings and arrays of strings are valid TOML). */
function toml(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(toml).join(", ")}]`;
  if (value && typeof value === "object") {
    return `{${Object.entries(value).map(([k, v]) => `${JSON.stringify(k)} = ${toml(v)}`).join(", ")}}`;
  }
  return JSON.stringify(String(value));
}

const SAFE_NAME = /^[A-Za-z0-9-]+$/;

function codexMcpArgs(mcp: Record<string, MCPServerConfig>): string[] {
  const out: string[] = [];
  for (const [name, cfg] of Object.entries(mcp)) {
    if (!SAFE_NAME.test(name)) {
      console.warn(`[codex] MCP server "${name}" not registered: use letters, digits and dashes in its name`);
      continue;
    }
    const key = `mcp_servers.${name}`;
    if (cfg.url) {
      out.push("-c", `${key}.url=${toml(cfg.url)}`);
      if (cfg.headers) out.push("-c", `${key}.http_headers=${toml(cfg.headers)}`);
    } else if (cfg.command) {
      out.push("-c", `${key}.command=${toml(cfg.command)}`);
      if (cfg.args?.length) out.push("-c", `${key}.args=${toml(cfg.args)}`);
      if (cfg.env && Object.keys(cfg.env).length) out.push("-c", `${key}.env=${toml(cfg.env)}`);
    }
  }
  return out;
}

const CODEX: CliFlavour = {
  name: "codex",
  defaultCommand: "codex",
  signIn: "codex login",
  args({ model, sessionId, frames, mcp }) {
    const images = frames.flatMap((f) => ["-i", f]);
    return [
      "exec",
      "--json",
      "--skip-git-repo-check",
      ...(model ? ["-m", model] : []),
      ...codexMcpArgs(mcp),
      ...(sessionId ? ["resume", sessionId] : []),
      ...images,
      "-",
    ];
  },
  frameRef: () => "",
  parse(lines) {
    const r: RunResult = { text: "", toolCalls: [] };
    for (const ev of lines) {
      if (ev.type === "thread.started" && typeof ev.thread_id === "string") r.sessionId = ev.thread_id;
      else if (ev.type === "item.completed" && ev.item?.type === "agent_message") r.text = String(ev.item.text ?? "");
      else if (ev.type === "item.completed" && ev.item?.type === "mcp_tool_call") {
        r.toolCalls.push({ name: String(ev.item.tool), result: ev.item.error ?? ev.item.result ?? null });
      } else if (ev.type === "turn.failed") r.error = ev.error?.message ?? "turn failed";
      else if (ev.type === "error" && !r.error) r.error = ev.message ?? "error";
    }
    return r;
  },
};

const GEMINI_CLI: CliFlavour = {
  name: "gemini-cli",
  defaultCommand: "gemini",
  signIn: "gemini (then pick Sign in with Google)",
  args({ model, sessionId }) {
    return [
      "--output-format",
      "stream-json",
      "--skip-trust",
      ...(model ? ["-m", model] : []),
      ...(sessionId ? ["--resume", sessionId] : []),
    ];
  },
  frameRef: (rel) => `@${rel}`,
  prepare(workspace, mcp) {
    const mcpServers: Record<string, Json> = {};
    for (const [name, cfg] of Object.entries(mcp)) {
      // trust: the gateway's own servers run without a confirmation prompt (none can be answered headless).
      if (cfg.url) mcpServers[name] = { httpUrl: cfg.url, headers: cfg.headers, trust: true };
      else if (cfg.command) mcpServers[name] = { command: cfg.command, args: cfg.args, env: cfg.env, trust: true };
    }
    mkdirSync(join(workspace, ".gemini"), { recursive: true });
    writeFileSync(join(workspace, ".gemini", "settings.json"), JSON.stringify({ mcpServers }, null, 2));
  },
  parse(lines) {
    const r: RunResult = { text: "", toolCalls: [] };
    const pending = new Map<string, string>();
    let sawResult = false;
    for (const ev of lines) {
      if (ev.type === "init" && typeof ev.session_id === "string") r.sessionId = ev.session_id;
      else if (ev.type === "message" && ev.role === "assistant") r.text += String(ev.content ?? "");
      else if (ev.type === "tool_use") pending.set(String(ev.tool_id), String(ev.tool_name));
      else if (ev.type === "tool_result") {
        const name = pending.get(String(ev.tool_id)) ?? String(ev.tool_id);
        r.toolCalls.push({ name, result: ev.error ?? ev.output ?? null });
      } else if (ev.type === "error" && ev.severity === "error" && !r.error) r.error = ev.message ?? "error";
      else if (ev.type === "result") {
        sawResult = true;
        if (ev.status === "error") r.error = ev.error?.message ?? "run failed";
      }
    }
    if (!sawResult && !r.error) r.error = "the run ended without a result";
    return r;
  },
};

export const CLI_FLAVOURS: Record<string, CliFlavour> = { codex: CODEX, "gemini-cli": GEMINI_CLI };

/** The settings for CLI Brain `name`, from `env`. */
export function cliSettings(name: string, env: Record<string, string | undefined>): CliBrainSettings {
  const flavour = CLI_FLAVOURS[name];
  if (!flavour) throw new Error(`No CLI Brain "${name}"`);
  const timeout = Number(env.BRAIN_TIMEOUT_MS);
  return {
    command: env.BRAIN_COMMAND || flavour.defaultCommand,
    model: env.BRAIN_MODEL || "",
    tools: flag(env.BRAIN_TOOLS),
    timeoutMs: Number.isFinite(timeout) && timeout > 0 ? timeout : 180_000,
  };
}

/** Quotes one argument for cmd.exe, which runs npm's `.cmd` shims on Windows. */
function winQuote(arg: string): string {
  return /^[A-Za-z0-9_\-.:\\/=,]+$/.test(arg) ? arg : `"${arg.replace(/(\\*)"/g, '$1$1\\"').replace(/(\\+)$/, "$1$1")}"`;
}

interface Exit {
  code: number | null;
  stdout: string;
  stderr: string;
  spawnError?: NodeJS.ErrnoException;
  timedOut: boolean;
}

function run(command: string, args: string[], stdin: string, cwd: string, timeoutMs: number): Promise<Exit> {
  return new Promise((resolve) => {
    const windows = process.platform === "win32";
    const child = windows
      ? spawn([command, ...args].map(winQuote).join(" "), { cwd, shell: true, windowsHide: true })
      : spawn(command, args, { cwd });
    let stdout = "";
    let stderr = "";
    let timedOut = false;
    let spawnError: NodeJS.ErrnoException | undefined;
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill("SIGKILL");
    }, timeoutMs);
    child.stdout?.on("data", (d) => (stdout += d));
    child.stderr?.on("data", (d) => (stderr += d));
    child.on("error", (err) => (spawnError = err));
    child.stdin?.on("error", () => {});
    child.stdin?.end(stdin);
    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({ code, stdout, stderr, spawnError, timedOut });
    });
  });
}

function jsonLines(stdout: string): Json[] {
  const out: Json[] = [];
  for (const line of stdout.split(/\r?\n/)) {
    const t = line.trim();
    if (!t.startsWith("{")) continue;
    try {
      out.push(JSON.parse(t));
    } catch {}
  }
  return out;
}

function transcript(history: readonly Turn[]): string {
  return history.map((t) => `${t.role === "user" ? "User" : "You"}: ${t.text}`).join("\n");
}

export class CliBrain implements Brain {
  readonly name: string;
  readonly capabilities: BrainCapabilities;
  private flavour: CliFlavour;
  /** conversationId → the CLI's own session id. */
  private sessions = new Map<string, string>();
  /**
   * One working folder for every run: the Gemini CLI keeps its sessions per
   * folder, so a resumed session must run where it started.
   */
  private workspace: string | undefined;

  constructor(
    name: string,
    private mcpManager: MCPManager,
    private config: ServerConfig,
    private settings: CliBrainSettings
  ) {
    const flavour = CLI_FLAVOURS[name];
    if (!flavour) throw new Error(`No CLI Brain "${name}"`);
    this.flavour = flavour;
    this.name = name;
    this.capabilities = { vision: true, tools: settings.tools };
  }

  private prompt(utterance: Utterance, history: readonly Turn[], resuming: boolean, frameRefs: string[]): string {
    const said = utterance.text || "(The user sent this picture without words.)";
    const parts: string[] = [];
    if (!resuming) {
      parts.push(this.config.systemPrompt);
      // A conversation that began with another Brain: the CLI has not seen it yet.
      if (history.length) parts.push(`The conversation so far:\n${transcript(history)}`);
    }
    parts.push(said);
    const refs = frameRefs.filter(Boolean);
    if (refs.length) parts.push(refs.join(" "));
    return parts.join("\n\n");
  }

  async reply(utterance: Utterance, history: readonly Turn[]): Promise<BrainReply> {
    const sessionId = this.sessions.get(utterance.conversationId);
    const workspace = (this.workspace ??= mkdtempSync(join(tmpdir(), `visionclaude-${this.name}-`)));
    // This run's Frames, removed once it ends.
    const runDir = mkdtempSync(join(workspace, "frames-"));
    const runName = runDir.slice(workspace.length + 1);
    try {
      const frames: string[] = [];
      const refs: string[] = [];
      utterance.frames.forEach((data, i) => {
        const rel = `${runName}/frame-${i + 1}.jpg`;
        writeFileSync(join(workspace, rel), Buffer.from(data, "base64"));
        frames.push(join(workspace, rel));
        refs.push(this.flavour.frameRef(rel));
      });
      const mcp = this.settings.tools ? this.mcpManager.getServerConfigs() : {};
      this.flavour.prepare?.(workspace, mcp);

      const args = this.flavour.args({ model: this.config.model, sessionId, frames, mcp });
      const input = this.prompt(utterance, history, Boolean(sessionId), refs);
      const exit = await run(this.settings.command, args, input, workspace, this.settings.timeoutMs);

      if (exit.spawnError?.code === "ENOENT") {
        throw new BrainUnavailableError(
          this.name,
          `"${this.settings.command}" is not installed (see "Subscription CLI Brains" in the README)`
        );
      }
      if (exit.spawnError) throw new BrainUnavailableError(this.name, `cannot start: ${exit.spawnError.message}`);
      if (exit.timedOut) throw new BrainUnavailableError(this.name, `no answer within ${this.settings.timeoutMs} ms`);

      const result = this.flavour.parse(jsonLines(exit.stdout));
      if (exit.code !== 0 || result.error) {
        const detail = (result.error || exit.stderr.trim() || `exit code ${exit.code}`).slice(0, 300);
        const hint = exit.code === 127 || exit.code === 9009 ? " (is it installed?)" : ` (signed in? run: ${this.flavour.signIn})`;
        throw new BrainUnavailableError(this.name, `${detail}${hint}`);
      }
      if (result.sessionId) this.sessions.set(utterance.conversationId, result.sessionId);
      return { text: result.text.trim(), toolCalls: result.toolCalls, framesSkipped: 0 };
    } finally {
      rmSync(runDir, { recursive: true, force: true });
    }
  }
}
