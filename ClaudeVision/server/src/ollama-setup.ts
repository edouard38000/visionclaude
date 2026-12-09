// Local model on the computer (ticket #29): the part of the Ollama setup that
// setup.sh and setup.ps1 share. It picks a vision model from the machine's
// memory, writes the Ollama Brain into server/.env, and checks that Ollama
// answers a picture through the same OpenAI-compatible Brain the gateway uses.
// Installing Ollama and `ollama pull` stay in the setup scripts.
//
// Needs no npm install (no package imports), so the setup scripts run it with
// `bun server/src/ollama-setup.ts <command>`:
//
//   pick  [--ram-gb N] [--vram-gb N] [--platform P] [--arch A]
//         prints "<model>\t<why>"; the flags replace detection (for dry runs and tests)
//   env   --file PATH --model M [--dry-run]
//         adds ollama to BRAIN_CHOICES and sets OLLAMA_MODEL (BRAIN=ollama too when
//         no other Brain is set up); --dry-run prints the new file instead
//   check --model M [--base-url http://localhost:11434]
//         reachable, model pulled, vision present, answers a picture; exit 1 if not
import { spawnSync } from "child_process";
import { existsSync, readFileSync, writeFileSync } from "fs";
import { totalmem } from "os";
import { OpenAICompatibleBrain, OPENAI_PRESETS } from "./brains/openai-compatible.js";
import type { MCPManager } from "./mcp-manager.js";

// ── Model choice ──
// Model names and download sizes from ollama.com/library/gemma4/tags, checked
// 2026-12-09 (Gemma 4 is the model docs.ollama.com/capabilities/vision uses).
// PLACEHOLDER: the default comes from the test script (#12) once it has run on
// Edouard's Mac and a Windows PC; until then these tiers are a reasoned guess.

export interface ModelTier {
  model: string;
  /** Smallest memory (GB) this tier is picked for. */
  minGb: number;
  /** Download size, for the README and the setup prompt. */
  download: string;
}

/** Tiers by RAM, for a Mac (unified memory) or a computer without a usable GPU. */
export const RAM_TIERS: ModelTier[] = [
  { model: "gemma4:e2b", minGb: 0, download: "~5 GB" },
  { model: "gemma4:e4b", minGb: 16, download: "~7 GB" },
  { model: "gemma4:26b", minGb: 32, download: "~17 GB" },
];

/** Tiers by graphics card memory (Windows or Linux with an NVIDIA or AMD card). */
export const VRAM_TIERS: ModelTier[] = [
  { model: "gemma4:e2b", minGb: 0, download: "~5 GB" },
  { model: "gemma4:e4b", minGb: 10, download: "~7 GB" },
  { model: "gemma4:26b", minGb: 20, download: "~17 GB" },
];

/** A graphics card with less than this is ignored: the model runs on the CPU. */
export const MIN_USEFUL_VRAM_GB = 6;
/** Without a GPU (not Apple Silicon, no usable card), bigger models answer too slowly. */
const CPU_ONLY_MAX = "gemma4:e4b";

export interface Hardware {
  platform: string;
  arch: string;
  ramGb: number;
  /** Dedicated graphics memory, when a card was found. */
  vramGb?: number;
}

export interface ModelChoice {
  model: string;
  why: string;
}

function tierFor(tiers: ModelTier[], gb: number): ModelTier {
  return [...tiers].reverse().find((t) => gb >= t.minGb) ?? tiers[0];
}

function gb(n: number): string {
  return `${Math.round(n)} GB`;
}

/** The vision model that suits `hw`. */
export function pickModel(hw: Hardware): ModelChoice {
  const appleSilicon = hw.platform === "darwin" && hw.arch === "arm64";
  if (appleSilicon) {
    return { model: tierFor(RAM_TIERS, hw.ramGb).model, why: `${gb(hw.ramGb)} unified memory (Apple Silicon)` };
  }
  if (hw.vramGb !== undefined && hw.vramGb >= MIN_USEFUL_VRAM_GB) {
    return { model: tierFor(VRAM_TIERS, hw.vramGb).model, why: `${gb(hw.vramGb)} graphics memory` };
  }
  let tier = tierFor(RAM_TIERS, hw.ramGb);
  const capIndex = RAM_TIERS.findIndex((t) => t.model === CPU_ONLY_MAX);
  if (RAM_TIERS.indexOf(tier) > capIndex) tier = RAM_TIERS[capIndex];
  return { model: tier.model, why: `${gb(hw.ramGb)} RAM, no usable GPU (runs on the CPU)` };
}

type Run = (cmd: string[]) => string | undefined;

function runCommand(cmd: string[]): string | undefined {
  const p = spawnSync(cmd[0], cmd.slice(1), { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], timeout: 15_000 });
  return p.status === 0 ? p.stdout : undefined; // undefined too when the command is not installed
}

// AMD and Intel cards: the driver's 64-bit memory size in the display adapter class
// (Win32_VideoController.AdapterRAM stops at 4 GB, so it is not used).
const WINDOWS_VRAM_PS =
  "Get-ItemProperty -Path 'HKLM:\\SYSTEM\\ControlSet001\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\0*' " +
  "-Name HardwareInformation.qwMemorySize -ErrorAction SilentlyContinue | " +
  "ForEach-Object { $_.'HardwareInformation.qwMemorySize' }";

/** The largest graphics card memory in GB, or undefined when none is found. */
export function detectVramGb(platform: string, run: Run = runCommand): number | undefined {
  if (platform === "darwin") return undefined; // unified memory: RAM is the budget
  const sizes: number[] = [];
  const nvidia = run(["nvidia-smi", "--query-gpu=memory.total", "--format=csv,noheader,nounits"]);
  for (const line of nvidia?.split(/\r?\n/) ?? []) {
    const mib = Number(line.trim());
    if (line.trim() && Number.isFinite(mib)) sizes.push(mib / 1024);
  }
  if (sizes.length === 0 && platform === "win32") {
    const reg = run(["powershell", "-NoProfile", "-Command", WINDOWS_VRAM_PS]);
    for (const line of reg?.split(/\r?\n/) ?? []) {
      const bytes = Number(line.trim());
      if (line.trim() && Number.isFinite(bytes)) sizes.push(bytes / 1024 ** 3);
    }
  }
  return sizes.length ? Math.max(...sizes) : undefined;
}

export function detectHardware(run: Run = runCommand): Hardware {
  return {
    platform: process.platform,
    arch: process.arch,
    ramGb: totalmem() / 1024 ** 3,
    vramGb: detectVramGb(process.platform, run),
  };
}

// ── server/.env ──

/** `text` (a .env file) with the Ollama Brain added. Other lines are kept as they are. */
export function withOllama(text: string, model: string): string {
  const lines = text.length ? text.replace(/\r?\n$/, "").split(/\r?\n/) : [];
  const get = (key: string) => {
    const line = lines.find((l) => l.startsWith(`${key}=`));
    return line === undefined ? undefined : line.slice(key.length + 1).trim();
  };
  const set = (key: string, value: string) => {
    const i = lines.findIndex((l) => l.startsWith(`${key}=`));
    if (i >= 0) lines[i] = `${key}=${value}`;
    else lines.push(`${key}=${value}`);
  };

  const choices = (get("BRAIN_CHOICES") ?? "").split(",").map((c) => c.trim()).filter(Boolean);
  if (!choices.map((c) => c.toLowerCase()).includes("ollama")) choices.push("ollama");
  set("BRAIN_CHOICES", choices.join(","));
  set("OLLAMA_MODEL", model);

  // BRAIN defaults to anthropic, which needs a key: without one the gateway would
  // not start, so Ollama answers first.
  const key = get("ANTHROPIC_API_KEY");
  if (!get("BRAIN") && (!key || key === "sk-ant-...")) set("BRAIN", "ollama");
  return lines.join("\n") + "\n";
}

// ── Health check ──

// A 32x32 red JPEG: the model is asked its colour.
export const RED_JPEG =
  "/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAIKADAAQAAAABAAAAIAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAIAAgAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMABgYGBgYGCgYGCg4KCgoOEg4ODg4SFxISEhISFxwXFxcXFxccHBwcHBwcHCIiIiIiIicnJycnLCwsLCwsLCwsLP/bAEMBBwcHCwoLEwoKEy4fGh8uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLv/dAAQAAv/aAAwDAQACEQMRAD8A86ooor44/pEKKKKAP//Q86ooor44/pEKKKKAP//Z";

export interface HealthReport {
  reachable: boolean;
  pulled: boolean;
  vision: boolean;
  /** The model's answer to the picture, when it gave one. */
  answer?: string;
  ok: boolean;
  lines: string[];
}

export const DEFAULT_OLLAMA_URL = OPENAI_PRESETS.ollama.baseUrl.replace(/\/v1$/, "");

function sameModel(a: string, b: string): boolean {
  const norm = (m: string) => (m.includes(":") ? m : `${m}:latest`);
  return norm(a) === norm(b);
}

/** Checks Ollama at `baseUrl` (no /v1) can answer a picture with `model`. */
export async function checkOllama(
  model: string,
  baseUrl = DEFAULT_OLLAMA_URL,
  timeoutMs = 180_000
): Promise<HealthReport> {
  const base = baseUrl.replace(/\/+$/, "").replace(/\/v1$/, "");
  const r: HealthReport = { reachable: false, pulled: false, vision: false, ok: false, lines: [] };
  const fail = (line: string) => {
    r.lines.push(`FAIL ${line}`);
    return r;
  };

  let tags: { models?: { name?: string; model?: string }[] };
  try {
    const res = await fetch(`${base}/api/tags`, { signal: AbortSignal.timeout(5_000) });
    if (!res.ok) return fail(`Ollama at ${base} answered ${res.status}`);
    tags = (await res.json()) as typeof tags;
  } catch {
    return fail(`Ollama is not reachable at ${base}: open the Ollama app (or run \`ollama serve\`)`);
  }
  r.reachable = true;
  r.lines.push(`ok   Ollama reachable at ${base}`);

  const names = (tags.models ?? []).map((m) => m.name ?? m.model ?? "");
  if (!names.some((n) => sameModel(n, model))) {
    return fail(`${model} is not pulled: run \`ollama pull ${model}\` while online`);
  }
  r.pulled = true;
  r.lines.push(`ok   ${model} is pulled`);

  try {
    const res = await fetch(`${base}/api/show`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ model }),
      signal: AbortSignal.timeout(10_000),
    });
    const show = (await res.json()) as { capabilities?: string[] };
    if (!show.capabilities?.includes("vision")) {
      return fail(`${model} has no vision (capabilities: ${show.capabilities?.join(", ") || "none"}): pick a vision model`);
    }
  } catch (err) {
    return fail(`could not read ${model}'s details: ${err instanceof Error ? err.message : err}`);
  }
  r.vision = true;
  r.lines.push(`ok   ${model} has vision`);

  // The same Brain the gateway runs for BRAIN=ollama, with no tools.
  const noTools = { getToolsForClaude: () => [], invokeTool: async () => ({}) } as unknown as MCPManager;
  const brain = new OpenAICompatibleBrain(
    noTools,
    { model, maxTokens: 50, systemPrompt: "Answer in one word." },
    {
      name: "ollama",
      baseUrl: `${base}/v1`,
      maxTokensField: OPENAI_PRESETS.ollama.maxTokensField,
      capabilities: { vision: true, tools: false },
      timeoutMs,
    }
  );
  try {
    const reply = await brain.reply(
      { text: "What colour fills this picture? One word.", frames: [RED_JPEG], conversationId: "ollama-setup-check" },
      []
    );
    r.answer = reply.text.trim();
  } catch (err) {
    return fail(`${model} did not answer the picture: ${err instanceof Error ? err.message : err}`);
  }
  if (!r.answer) return fail(`${model} gave an empty answer to the picture`);
  const saw = /red/i.test(r.answer) ? "saw red" : "expected red; it still answered";
  r.lines.push(`ok   ${model} answered the picture: "${r.answer}" (${saw})`);
  r.ok = true;
  return r;
}

// ── Command line ──

function arg(argv: string[], name: string): string | undefined {
  const i = argv.indexOf(`--${name}`);
  return i >= 0 ? argv[i + 1] : undefined;
}

function num(value: string | undefined): number | undefined {
  if (value === undefined) return undefined;
  const n = Number(value);
  if (!Number.isFinite(n)) throw new Error(`not a number: ${value}`);
  return n;
}

export async function main(argv: string[]): Promise<number> {
  const [command, ...rest] = argv;
  if (command === "pick") {
    const ram = num(arg(rest, "ram-gb"));
    const vram = num(arg(rest, "vram-gb"));
    const platform = arg(rest, "platform") ?? process.platform;
    const hw: Hardware = {
      platform,
      arch: arg(rest, "arch") ?? process.arch,
      ramGb: ram ?? totalmem() / 1024 ** 3,
      // Given RAM without VRAM means "no card", so a dry run never probes the GPU.
      vramGb: vram ?? (ram === undefined ? detectVramGb(platform) : undefined),
    };
    const choice = pickModel(hw);
    console.log(`${choice.model}\t${choice.why}`);
    return 0;
  }
  if (command === "env") {
    const file = arg(rest, "file");
    const model = arg(rest, "model");
    if (!file || !model) throw new Error("env needs --file and --model");
    const before = existsSync(file) ? readFileSync(file, "utf8") : "";
    const after = withOllama(before, model);
    if (rest.includes("--dry-run")) process.stdout.write(after);
    else writeFileSync(file, after);
    return 0;
  }
  if (command === "check") {
    const model = arg(rest, "model");
    if (!model) throw new Error("check needs --model");
    const report = await checkOllama(model, arg(rest, "base-url"));
    for (const line of report.lines) console.log(line);
    return report.ok ? 0 : 1;
  }
  console.error("usage: ollama-setup.ts pick|env|check (see the top of this file)");
  return 2;
}

// Run as a script (bun or node), not when a test imports it.
if (/ollama-setup\.(ts|js)$/.test(process.argv[1] ?? "")) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (err) => {
      console.error(err instanceof Error ? err.message : err);
      process.exit(2);
    }
  );
}
