// The computer side of the app's first-run onboarding (spec #25, ticket #35).
// The phone asks the computer for its specs, gets the model the shared table
// (model-table.ts) picks for them, has Ollama download it with progress and
// resume, and makes it a Brain. Web-standard Request -> Response handlers, so
// the gateway (Express, in index.ts) and the channel server (Bun) serve the
// same routes. No package imports: the channel loads this file too.
//
//   GET  /onboarding/specs           OS, chip, RAM, GPU/VRAM, free disk, Ollama, the pick
//   POST /onboarding/pull            {model, confirmedBytes}: starts (or resumes) the download
//   GET  /onboarding/pull?model=M    the download's progress
//   POST /onboarding/use             {model}: the model becomes the Ollama Brain (server/.env)
import { spawnSync } from "child_process";
import { existsSync, readFileSync, statfsSync, writeFileSync } from "fs";
import { cpus, homedir, release, totalmem } from "os";
import { pickModel, tierOf } from "./model-table.js";
import type { ModelTier } from "./model-table.js";
import { withOllama } from "./ollama-env.js";

const GIB = 1024 ** 3;

/** Free space kept on top of a download, so the computer isn't left full. */
export const DISK_HEADROOM_BYTES = 2 * GIB;

export const DEFAULT_OLLAMA_BASE = "http://localhost:11434";

// ── Spec report ──

export interface Gpu {
  name: string;
  /** Dedicated graphics memory; absent for unified memory (Apple Silicon) or unknown. */
  vramGb?: number;
}

export interface SpecReport {
  /** "macOS 15.2", "Windows 11 (build 22631)", "Linux 6.8". */
  os: string;
  platform: string;
  arch: string;
  /** "Apple M2 Pro", "AMD Ryzen 7 7800X3D 8-Core Processor". */
  chip: string;
  ramGb: number;
  gpus: Gpu[];
  /** Free space where Ollama keeps its models. */
  freeDiskGb: number;
  ollama: { installed: boolean; running: boolean; models: string[] };
  recommendation: {
    model: string | null;
    why: string;
    download?: string;
    downloadBytes?: number;
    speed?: string;
    /** Already pulled into Ollama. */
    pulled?: boolean;
  };
  /** The one command that installs Ollama on this computer, when it is missing. */
  setupCommand: string;
}

/** Runs a command; its stdout, or undefined when it failed or isn't installed. */
export type Run = (cmd: string[]) => string | undefined;

export function runCommand(cmd: string[]): string | undefined {
  const p = spawnSync(cmd[0], cmd.slice(1), { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], timeout: 15_000 });
  return p.status === 0 ? p.stdout : undefined;
}

/** Everything the report reads from the machine, so tests can stub the computer. */
export interface SpecProbe {
  platform: string;
  arch: string;
  /** os.release(): the kernel version (Darwin 24.x, Windows 10.0.22631). */
  release: string;
  cpuModel: string;
  totalBytes: number;
  freeDiskBytes: number;
  run: Run;
  ollamaBase: string;
  fetch: typeof fetch;
}

export function liveProbe(ollamaBase = process.env.OLLAMA_HOST_URL || DEFAULT_OLLAMA_BASE): SpecProbe {
  return {
    platform: process.platform,
    arch: process.arch,
    release: release(),
    cpuModel: cpus()[0]?.model?.trim() || "unknown",
    totalBytes: totalmem(),
    freeDiskBytes: freeDiskBytes(ollamaModelsDir()),
    run: runCommand,
    ollamaBase,
    fetch: globalThis.fetch.bind(globalThis),
  };
}

/** Where Ollama keeps its models (OLLAMA_MODELS, else ~/.ollama). */
export function ollamaModelsDir(env = process.env, home = homedir()): string {
  return env.OLLAMA_MODELS || home;
}

export function freeDiskBytes(dir: string): number {
  try {
    const s = statfsSync(dir);
    return Number(s.bavail) * Number(s.bsize);
  } catch {
    return 0;
  }
}

/** The OS name in plain words. */
export function osName(platform: string, kernel: string, run: Run): string {
  if (platform === "darwin") {
    const v = run(["sw_vers", "-productVersion"])?.trim();
    return v ? `macOS ${v}` : `macOS (Darwin ${kernel})`;
  }
  if (platform === "win32") {
    // Windows 11 still reports 10.0; its builds start at 22000.
    const build = Number(kernel.split(".")[2]);
    const name = Number.isFinite(build) && build >= 22000 ? "Windows 11" : "Windows 10";
    return Number.isFinite(build) ? `${name} (build ${build})` : `Windows ${kernel}`;
  }
  return `${platform === "linux" ? "Linux" : platform} ${kernel}`;
}

/** nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits */
export function parseNvidiaSmi(out: string | undefined): Gpu[] {
  const gpus: Gpu[] = [];
  for (const line of out?.split(/\r?\n/) ?? []) {
    const cut = line.lastIndexOf(",");
    if (cut < 0) continue;
    const name = line.slice(0, cut).trim();
    const mib = Number(line.slice(cut + 1).trim());
    if (name && Number.isFinite(mib)) gpus.push({ name, vramGb: round1(mib / 1024) });
  }
  return gpus;
}

// Windows cards that nvidia-smi doesn't see (AMD, Intel): names from
// Win32_VideoController, memory from the driver's 64-bit qwMemorySize
// (AdapterRAM stops at 4 GB). One "name<TAB>bytes" line per card.
export const WINDOWS_GPUS_PS =
  "$cls='HKLM:\\SYSTEM\\ControlSet001\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}'; " +
  "Get-ChildItem $cls -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\\d{4}$' } | " +
  "ForEach-Object { $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue; " +
  "if ($p.DriverDesc) { \"$($p.DriverDesc)`t$($p.'HardwareInformation.qwMemorySize')\" } }";

export function parseWindowsGpus(out: string | undefined): Gpu[] {
  const gpus: Gpu[] = [];
  for (const line of out?.split(/\r?\n/) ?? []) {
    const [name, bytes] = line.split("\t");
    if (!name?.trim()) continue;
    const n = Number(bytes?.trim());
    gpus.push(bytes?.trim() && Number.isFinite(n) && n > 0 ? { name: name.trim(), vramGb: round1(n / GIB) } : { name: name.trim() });
  }
  return gpus;
}

export function detectGpus(platform: string, chip: string, run: Run): Gpu[] {
  if (platform === "darwin") return [{ name: chip }]; // unified memory: RAM is the budget
  const nvidia = parseNvidiaSmi(run(["nvidia-smi", "--query-gpu=name,memory.total", "--format=csv,noheader,nounits"]));
  if (nvidia.length || platform !== "win32") return nvidia;
  return parseWindowsGpus(run(["powershell", "-NoProfile", "-Command", WINDOWS_GPUS_PS]));
}

function round1(n: number): number {
  return Math.round(n * 10) / 10;
}

export async function ollamaState(base: string, run: Run, f: typeof fetch): Promise<SpecReport["ollama"]> {
  try {
    const res = await f(`${base}/api/tags`, { signal: AbortSignal.timeout(3_000) });
    if (res.ok) {
      const tags = (await res.json()) as { models?: { name?: string; model?: string }[] };
      return { installed: true, running: true, models: (tags.models ?? []).map((m) => m.name ?? m.model ?? "").filter(Boolean) };
    }
  } catch {}
  return { installed: run(["ollama", "--version"]) !== undefined, running: false, models: [] };
}

export function sameModel(a: string, b: string): boolean {
  const norm = (m: string) => (m.includes(":") ? m : `${m}:latest`);
  return norm(a) === norm(b);
}

export function setupCommand(platform: string): string {
  return platform === "win32" ? ".\\setup.ps1 -OllamaOnly" : "./setup.sh --ollama-only";
}

export async function specReport(probe: SpecProbe): Promise<SpecReport> {
  const ramGb = round1(probe.totalBytes / GIB);
  const gpus = detectGpus(probe.platform, probe.cpuModel, probe.run);
  const vram = gpus.map((g) => g.vramGb).filter((v): v is number => v !== undefined);
  const choice = pickModel({
    platform: probe.platform,
    arch: probe.arch,
    ramGb,
    vramGb: vram.length ? Math.max(...vram) : undefined,
  });
  const ollama = await ollamaState(probe.ollamaBase, probe.run, probe.fetch);
  const tier = choice.tier;
  return {
    os: osName(probe.platform, probe.release, probe.run),
    platform: probe.platform,
    arch: probe.arch,
    chip: probe.cpuModel,
    ramGb,
    gpus,
    freeDiskGb: round1(probe.freeDiskBytes / GIB),
    ollama,
    recommendation: tier
      ? {
          model: tier.model,
          why: choice.why,
          download: tier.download,
          downloadBytes: tier.downloadBytes,
          speed: tier.speed,
          pulled: ollama.models.some((m) => sameModel(m, tier.model)),
        }
      : { model: null, why: choice.why },
    setupCommand: setupCommand(probe.platform),
  };
}

// ── Download (ollama pull) with progress and resume ──

export interface PullStatus {
  model: string;
  state: "idle" | "pulling" | "done" | "failed";
  /** Ollama's last status line ("pulling manifest", "verifying sha256 digest"...). */
  status?: string;
  completedBytes: number;
  totalBytes: number;
  /** Connections made so far: more than 1 means it resumed after a drop. */
  attempts: number;
  error?: string;
}

export interface PullOptions {
  base: string;
  fetch: typeof fetch;
  /** Reconnects after a dropped connection before giving up. */
  maxAttempts?: number;
  retryDelayMs?: number;
}

/**
 * One background `ollama pull` per model. The phone reads its progress, so the
 * download carries on while the phone sleeps. A dropped connection reconnects:
 * Ollama keeps the parts it has and goes on from there.
 */
export class PullJobs {
  private jobs = new Map<string, PullStatus>();

  constructor(private opts: PullOptions) {}

  status(model: string): PullStatus {
    return this.jobs.get(model) ?? { model, state: "idle", completedBytes: 0, totalBytes: 0, attempts: 0 };
  }

  /** Starts the download, unless it is already running or done. */
  start(model: string): PullStatus {
    const current = this.jobs.get(model);
    if (current && (current.state === "pulling" || current.state === "done")) return current;
    const job: PullStatus = {
      model,
      state: "pulling",
      completedBytes: current?.completedBytes ?? 0,
      totalBytes: current?.totalBytes ?? 0,
      attempts: current?.attempts ?? 0,
    };
    this.jobs.set(model, job);
    void this.run(job);
    return job;
  }

  /** Resolves when `model`'s job is no longer pulling (for tests). */
  async settled(model: string, timeoutMs = 10_000): Promise<PullStatus> {
    const end = Date.now() + timeoutMs;
    while (this.status(model).state === "pulling" && Date.now() < end) await new Promise((r) => setTimeout(r, 10));
    return this.status(model);
  }

  private async run(job: PullStatus): Promise<void> {
    const limit = job.attempts + (this.opts.maxAttempts ?? 5);
    const parts = new Map<string, { total: number; completed: number }>();
    while (job.attempts < limit) {
      job.attempts += 1;
      try {
        const outcome = await this.once(job, parts);
        if (outcome === "done") {
          job.state = "done";
          job.error = undefined;
          return;
        }
        if (outcome !== "dropped") {
          // Ollama refused (unknown model, no space...): reconnecting won't help.
          job.state = "failed";
          job.error = outcome.error;
          return;
        }
        job.error = "connection dropped";
      } catch (err) {
        job.error = err instanceof Error ? err.message : String(err);
      }
      await new Promise((r) => setTimeout(r, this.opts.retryDelayMs ?? 2_000));
    }
    job.state = "failed";
    job.error = `download stopped after ${job.attempts} tries (${job.error ?? "no answer"}); try again to resume`;
  }

  private async once(
    job: PullStatus,
    parts: Map<string, { total: number; completed: number }>
  ): Promise<"done" | "dropped" | { error: string }> {
    const res = await this.opts.fetch(`${this.opts.base}/api/pull`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ model: job.model, stream: true }),
    });
    if (!res.ok || !res.body) {
      const text = await res.text().catch(() => "");
      return res.status >= 500 ? "dropped" : { error: `Ollama answered ${res.status}: ${text.slice(0, 200)}` };
    }
    const reader = res.body.getReader();
    const decoder = new TextDecoder();
    let buffered = "";
    for (;;) {
      let chunk: ReadableStreamReadResult<Uint8Array>;
      try {
        chunk = await reader.read();
      } catch {
        return "dropped";
      }
      if (chunk.done) break;
      buffered += decoder.decode(chunk.value, { stream: true });
      let nl: number;
      while ((nl = buffered.indexOf("\n")) >= 0) {
        const line = buffered.slice(0, nl).trim();
        buffered = buffered.slice(nl + 1);
        if (!line) continue;
        let msg: { status?: string; digest?: string; total?: number; completed?: number; error?: string };
        try {
          msg = JSON.parse(line);
        } catch {
          continue;
        }
        if (msg.error) return { error: msg.error };
        if (msg.status) job.status = msg.status;
        if (msg.digest && msg.total) {
          const part = parts.get(msg.digest) ?? { total: 0, completed: 0 };
          part.total = msg.total;
          part.completed = Math.max(part.completed, msg.completed ?? 0);
          parts.set(msg.digest, part);
          job.totalBytes = [...parts.values()].reduce((s, p) => s + p.total, 0);
          job.completedBytes = [...parts.values()].reduce((s, p) => s + p.completed, 0);
        }
        if (msg.status === "success") {
          job.completedBytes = job.totalBytes;
          return "done";
        }
      }
    }
    // The stream ended before "success": the connection to Ollama (or Ollama's
    // to the registry) dropped.
    return "dropped";
  }
}

// ── Making the model a Brain ──

/** Adds the Ollama Brain with `model` to the .env at `file` (created if missing). */
export function writeOllamaEnv(file: string, model: string): void {
  const before = existsSync(file) ? readFileSync(file, "utf8") : "";
  writeFileSync(file, withOllama(before, model));
}

// ── Routes ──

export interface OnboardingContext {
  probe: () => SpecProbe;
  jobs: PullJobs;
  /** The server/.env the Ollama Brain is written to. */
  envFile: string;
  /** Called once the model is in .env: the gateway offers it from now on. */
  onUseModel?: (model: string) => void | Promise<void>;
}

function json(body: unknown, status = 200): Response {
  return Response.json(body, { status });
}

/** Problems carry the onboarding step the user fixes them in. */
function problem(status: number, step: string, error: string, extra: Record<string, unknown> = {}): Response {
  return json({ error, step, ...extra }, status);
}

async function bodyOf(req: Request): Promise<Record<string, unknown>> {
  try {
    return (await req.json()) as Record<string, unknown>;
  } catch {
    return {};
  }
}

function tableModel(model: unknown, machine: SpecProbe): ModelTier | undefined {
  return typeof model === "string" ? tierOf(model, machine) : undefined;
}

/** The onboarding routes; null when `req` is not one of them. */
export async function handleOnboarding(req: Request, ctx: OnboardingContext): Promise<Response | null> {
  const url = new URL(req.url);
  const path = url.pathname.replace(/\/+$/, "");

  if (path === "/onboarding/specs" && req.method === "GET") {
    return json(await specReport(ctx.probe()));
  }

  if (path === "/onboarding/pull" && req.method === "GET") {
    const model = url.searchParams.get("model");
    if (!model) return problem(400, "download", "model is missing");
    return json(ctx.jobs.status(model));
  }

  if (path === "/onboarding/pull" && req.method === "POST") {
    const body = await bodyOf(req);
    const probe = ctx.probe();
    const tier = tableModel(body.model, probe);
    if (!tier) return problem(400, "download", `${String(body.model)} is not in the model table`);
    const job = ctx.jobs.status(tier.model);
    if (job.state === "pulling" || job.state === "done") return json(job, 202);

    // The user saw the size and said yes to it: a bigger download asks again.
    const confirmed = Number(body.confirmedBytes);
    if (!Number.isFinite(confirmed) || confirmed < tier.downloadBytes) {
      return problem(409, "download", `confirm the ${tier.download} download first`, { downloadBytes: tier.downloadBytes });
    }

    const ollama = await ollamaState(probe.ollamaBase, probe.run, probe.fetch);
    if (!ollama.running) {
      return problem(
        503,
        "ollama",
        ollama.installed
          ? "Ollama is installed but not running: open the Ollama app on the computer"
          : `Ollama is not installed: run ${setupCommand(probe.platform)} on the computer`,
        { setupCommand: setupCommand(probe.platform) }
      );
    }
    if (ollama.models.some((m) => sameModel(m, tier.model))) {
      return json({ ...job, state: "done", completedBytes: tier.downloadBytes, totalBytes: tier.downloadBytes }, 200);
    }
    const needed = tier.downloadBytes + DISK_HEADROOM_BYTES;
    if (probe.freeDiskBytes < needed) {
      return problem(
        507,
        "disk",
        `not enough free disk: ${tier.model} needs ${Math.ceil(needed / GIB)} GB free, the computer has ${Math.floor(probe.freeDiskBytes / GIB)} GB`,
        { neededBytes: needed, freeBytes: probe.freeDiskBytes }
      );
    }
    return json(ctx.jobs.start(tier.model), 202);
  }

  if (path === "/onboarding/use" && req.method === "POST") {
    const body = await bodyOf(req);
    const model = typeof body.model === "string" ? body.model.trim() : "";
    if (!model) return problem(400, "brain", "model is missing");
    try {
      writeOllamaEnv(ctx.envFile, model);
      await ctx.onUseModel?.(model);
    } catch (err) {
      return problem(500, "brain", `could not set up the Ollama Brain: ${err instanceof Error ? err.message : err}`);
    }
    return json({ ok: true, brain: "ollama", model });
  }

  return null;
}
