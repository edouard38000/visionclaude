// First-run onboarding, the computer side (ticket #35): the shared model table,
// the spec report from a stubbed computer, and the download against a stub of
// Ollama's API that can drop the connection. No real Ollama, no download: every
// URL is 127.0.0.1. Run with `bun test` from ClaudeVision/server.
import { afterAll, beforeEach, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { MIN_RAM_GB_FOR_ANY_MODEL, pickModel, RAM_TIERS, tierOf, VRAM_TIERS } from "../src/model-table";
import {
  handleOnboarding,
  osName,
  parseNvidiaSmi,
  parseWindowsGpus,
  PullJobs,
  specReport,
  type OnboardingContext,
  type Run,
  type SpecProbe,
} from "../src/onboarding";
import * as setup from "../src/ollama-setup";

const GIB = 1024 ** 3;
const SCRIPT = join(import.meta.dir, "..", "src", "ollama-setup.ts");

// ── The one model table ──

test("the setup scripts and onboarding read the same table", () => {
  expect(setup.RAM_TIERS).toBe(RAM_TIERS);
  expect(setup.VRAM_TIERS).toBe(VRAM_TIERS);
  expect(setup.pickModel).toBe(pickModel);
});

test("each RAM tier, on a Mac", () => {
  const mac = (ramGb: number) => pickModel({ platform: "darwin", arch: "arm64", ramGb });
  expect(mac(8).model).toBe("gemma4:e2b");
  expect(mac(16).model).toBe("gemma4:e4b");
  expect(mac(32).model).toBe("gemma4:26b");
  expect(mac(16).tier?.downloadBytes).toBe(9 * GIB);
  expect(mac(16).tier?.speed).toBeTruthy();
});

test("a Mac with Apple Silicon gets the MLX build's size, other computers the GGUF size", () => {
  const appleSilicon = { platform: "darwin", arch: "arm64" };
  const intelMac = { platform: "darwin", arch: "x64" };
  const pc = { platform: "win32", arch: "x64" };
  expect(pickModel({ ...appleSilicon, ramGb: 8 }).tier).toMatchObject({ download: "~7.5 GB", downloadBytes: 7 * GIB });
  expect(pickModel({ ...appleSilicon, ramGb: 16 }).tier).toMatchObject({ download: "~9.5 GB", downloadBytes: 9 * GIB });
  expect(pickModel({ ...appleSilicon, ramGb: 32 }).tier).toMatchObject({ download: "~16 GB", downloadBytes: 16 * GIB });
  expect(pickModel({ ...intelMac, ramGb: 16 }).tier).toMatchObject({ model: "gemma4:e4b", download: "~6.6 GB", downloadBytes: 7 * GIB });
  expect(pickModel({ ...pc, ramGb: 16, vramGb: 8 }).tier).toMatchObject({ download: "~4.6 GB", downloadBytes: 5 * GIB });
  expect(pickModel({ ...pc, ramGb: 16, vramGb: 24 }).tier).toMatchObject({ download: "~19 GB", downloadBytes: 18 * GIB });
  expect(tierOf("gemma4:e4b", appleSilicon)?.downloadBytes).toBe(9 * GIB);
  expect(tierOf("gemma4:e4b", pc)?.downloadBytes).toBe(7 * GIB);
  // The table itself keeps the GGUF size.
  expect(RAM_TIERS.find((t) => t.model === "gemma4:e4b")?.downloadBytes).toBe(7 * GIB);
});

test("each graphics-card tier, on Windows", () => {
  const pc = (vramGb: number) => pickModel({ platform: "win32", arch: "x64", ramGb: 16, vramGb }).model;
  expect(pc(8)).toBe("gemma4:e2b");
  expect(pc(12)).toBe("gemma4:e4b");
  expect(pc(24)).toBe("gemma4:26b");
});

test("too small for any model: no model and why", () => {
  for (const hw of [
    { platform: "darwin", arch: "arm64", ramGb: 4 },
    { platform: "win32", arch: "x64", ramGb: 6 },
    { platform: "win32", arch: "x64", ramGb: 4, vramGb: 2 }, // a card too small to use
  ]) {
    const choice = pickModel(hw);
    expect(choice.model).toBeNull();
    expect(choice.tier).toBeUndefined();
    expect(choice.why).toContain(`${MIN_RAM_GB_FOR_ANY_MODEL} GB`);
  }
  // A usable card still runs a model when RAM is low.
  expect(pickModel({ platform: "win32", arch: "x64", ramGb: 4, vramGb: 8 }).model).toBe("gemma4:e2b");
});

test("`pick` on a machine too small prints the reason and exits 3", () => {
  const p = Bun.spawnSync([process.execPath, SCRIPT, "pick", "--ram-gb", "4", "--platform", "darwin", "--arch", "arm64"]);
  expect(p.exitCode).toBe(3);
  const [model, why] = p.stdout.toString().replace(/\r?\n$/, "").split("\t");
  expect(model).toBe("");
  expect(why).toContain("4 GB");
});

// ── Spec report parsing ──

test("nvidia-smi names and memory", () => {
  expect(parseNvidiaSmi("NVIDIA GeForce RTX 4070, 12282\nNVIDIA RTX A2000, 6138\n")).toEqual([
    { name: "NVIDIA GeForce RTX 4070", vramGb: 12 },
    { name: "NVIDIA RTX A2000", vramGb: 6 },
  ]);
  expect(parseNvidiaSmi(undefined)).toEqual([]);
  expect(parseNvidiaSmi("garbage")).toEqual([]);
});

test("Windows cards from the registry, with or without memory", () => {
  expect(parseWindowsGpus("AMD Radeon RX 7800 XT\t17163091968\r\nMicrosoft Basic Display Adapter\t\r\n")).toEqual([
    { name: "AMD Radeon RX 7800 XT", vramGb: 16 },
    { name: "Microsoft Basic Display Adapter" },
  ]);
});

test("OS names in plain words", () => {
  const swVers: Run = (cmd) => (cmd[0] === "sw_vers" ? "15.2\n" : undefined);
  expect(osName("darwin", "24.2.0", swVers)).toBe("macOS 15.2");
  expect(osName("darwin", "24.2.0", () => undefined)).toBe("macOS (Darwin 24.2.0)");
  expect(osName("win32", "10.0.22631", () => undefined)).toBe("Windows 11 (build 22631)");
  expect(osName("win32", "10.0.19045", () => undefined)).toBe("Windows 10 (build 19045)");
  expect(osName("linux", "6.8.0", () => undefined)).toBe("Linux 6.8.0");
});

// ── A stub of Ollama's API ──

type Mode = "ok" | "drop-once" | "drop-always" | "error";
let mode: Mode = "ok";
let pulls = 0;
let tags: string[] = [];

/** Ollama's pull stream for one 1000-byte layer, split at `stopAt` when dropping. */
function pullStream(stopAt?: number): ReadableStream<Uint8Array> {
  const enc = new TextEncoder();
  const line = (o: object) => enc.encode(JSON.stringify(o) + "\n");
  return new ReadableStream({
    start(c) {
      c.enqueue(line({ status: "pulling manifest" }));
      const from = pulls > 1 ? 600 : 0; // a second connection resumes where the first stopped
      for (const done of [from, 300, 600, 1000].filter((n) => n >= from)) {
        if (stopAt !== undefined && done > stopAt) {
          c.close(); // connection dropped: no "success"
          return;
        }
        c.enqueue(line({ status: "pulling abc", digest: "sha256:abc", total: 1000, completed: done }));
      }
      c.enqueue(line({ status: "verifying sha256 digest" }));
      c.enqueue(line({ status: "success" }));
      c.close();
    },
  });
}

const ollama = Bun.serve({
  port: 0,
  async fetch(req) {
    const url = new URL(req.url);
    if (url.pathname === "/api/tags") return Response.json({ models: tags.map((name) => ({ name })) });
    if (url.pathname === "/api/pull") {
      pulls += 1;
      const body = (await req.json()) as { model: string; stream: boolean };
      expect(body.stream).toBe(true);
      if (mode === "error") return new Response(JSON.stringify({ error: "pull model manifest: file does not exist" }) + "\n");
      const stopAt = mode === "drop-always" || (mode === "drop-once" && pulls === 1) ? 600 : undefined;
      return new Response(pullStream(stopAt));
    }
    return new Response("not found", { status: 404 });
  },
});
const OLLAMA = `http://127.0.0.1:${ollama.port}`;

const tmp = mkdtempSync(join(tmpdir(), "visionclaude-onboarding-"));
afterAll(() => {
  ollama.stop(true);
  rmSync(tmp, { recursive: true, force: true });
});

beforeEach(() => {
  mode = "ok";
  pulls = 0;
  tags = [];
});

/** A stubbed computer: a 16 GB Apple Silicon Mac unless told otherwise. */
function probe(over: Partial<SpecProbe> = {}): SpecProbe {
  return {
    platform: "darwin",
    arch: "arm64",
    release: "24.2.0",
    cpuModel: "Apple M2 Pro",
    totalBytes: 16 * GIB,
    freeDiskBytes: 100 * GIB,
    run: (cmd) => (cmd[0] === "sw_vers" ? "15.2\n" : cmd[0] === "ollama" ? "ollama version 0.13.0\n" : undefined),
    ollamaBase: OLLAMA,
    fetch: globalThis.fetch.bind(globalThis),
    ...over,
  };
}

function context(over: Partial<SpecProbe> = {}, onUse?: (m: string) => void): OnboardingContext {
  return {
    probe: () => probe(over),
    jobs: new PullJobs({ base: OLLAMA, fetch: globalThis.fetch.bind(globalThis), retryDelayMs: 1, maxAttempts: 3 }),
    envFile: join(tmp, `env-${Math.random()}`),
    onUseModel: onUse,
  };
}

async function call(ctx: OnboardingContext, method: string, path: string, body?: object) {
  const res = await handleOnboarding(
    new Request(`http://computer${path}`, {
      method,
      headers: { "content-type": "application/json" },
      body: body ? JSON.stringify(body) : undefined,
    }),
    ctx
  );
  if (!res) return { status: 404, body: {} as Record<string, any> };
  return { status: res.status, body: (await res.json()) as Record<string, any> };
}

// ── Spec report ──

test("a Mac's report: OS, chip, RAM, GPU, free disk, Ollama and the pick", async () => {
  tags = ["llava:latest"];
  const r = await specReport(probe());
  expect(r.os).toBe("macOS 15.2");
  expect(r.chip).toBe("Apple M2 Pro");
  expect(r.ramGb).toBe(16);
  expect(r.gpus).toEqual([{ name: "Apple M2 Pro" }]);
  expect(r.freeDiskGb).toBe(100);
  expect(r.ollama).toEqual({ installed: true, running: true, models: ["llava:latest"] });
  expect(r.recommendation).toMatchObject({ model: "gemma4:e4b", download: "~9.5 GB", downloadBytes: 9 * GIB, pulled: false });
  expect(r.setupCommand).toBe("./setup.sh --ollama-only");
});

test("a Windows PC's report reads its card's memory, and Ollama not running", async () => {
  const run: Run = (cmd) =>
    cmd[0] === "nvidia-smi" ? "NVIDIA GeForce RTX 4090, 24564\n" : cmd[0] === "ollama" ? "ollama version 0.13.0" : undefined;
  const r = await specReport(
    probe({ platform: "win32", arch: "x64", release: "10.0.22631", cpuModel: "AMD Ryzen 7", totalBytes: 32 * GIB, run, ollamaBase: "http://127.0.0.1:9" })
  );
  expect(r.os).toBe("Windows 11 (build 22631)");
  expect(r.gpus).toEqual([{ name: "NVIDIA GeForce RTX 4090", vramGb: 24 }]);
  expect(r.recommendation.model).toBe("gemma4:26b");
  expect(r.ollama).toEqual({ installed: true, running: false, models: [] });
  expect(r.setupCommand).toBe(".\\setup.ps1 -OllamaOnly");
});

test("a computer too small for any model gets no model and why", async () => {
  const r = await specReport(probe({ totalBytes: 4 * GIB }));
  expect(r.recommendation.model).toBeNull();
  expect(r.recommendation.why).toContain("8 GB");
});

test("the model already pulled is reported", async () => {
  tags = ["gemma4:e4b"];
  expect((await specReport(probe())).recommendation.pulled).toBe(true);
});

// ── Download ──

test("the download asks first: no confirmed size, no download", async () => {
  const ctx = context();
  const r = await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b" });
  expect(r.status).toBe(409);
  expect(r.body.step).toBe("download");
  expect(r.body.downloadBytes).toBe(9 * GIB);
  // A yes to a smaller size isn't a yes to this one (the PC size, on a Mac).
  expect((await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 7 * GIB })).status).toBe(409);
  expect(pulls).toBe(0);
});

test("the download checks free disk before it starts", async () => {
  const r = await call(context({ freeDiskBytes: 10 * GIB }), "POST", "/onboarding/pull", {
    model: "gemma4:e4b",
    confirmedBytes: 9 * GIB,
  });
  expect(r.status).toBe(507);
  expect(r.body.step).toBe("disk");
  expect(r.body.error).toContain("11 GB free");
  expect(pulls).toBe(0);
});

test("only the table's models, and only with Ollama running", async () => {
  expect((await call(context(), "POST", "/onboarding/pull", { model: "evil; rm -rf", confirmedBytes: 1e12 })).status).toBe(400);
  const down = await call(context({ ollamaBase: "http://127.0.0.1:9" }), "POST", "/onboarding/pull", {
    model: "gemma4:e4b",
    confirmedBytes: 9 * GIB,
  });
  expect(down.status).toBe(503);
  expect(down.body.step).toBe("ollama");
  expect(down.body.error).toContain("not running");
});

test("the download shows progress and ends done", async () => {
  const ctx = context();
  const start = await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 9 * GIB });
  expect(start.status).toBe(202);
  const done = await ctx.jobs.settled("gemma4:e4b");
  expect(done).toMatchObject({ state: "done", completedBytes: 1000, totalBytes: 1000, attempts: 1 });
  const read = await call(ctx, "GET", "/onboarding/pull?model=gemma4:e4b");
  expect(read.body.state).toBe("done");
  // Asking again doesn't download twice.
  await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 9 * GIB });
  expect(pulls).toBe(1);
});

test("a dropped connection resumes and finishes", async () => {
  mode = "drop-once";
  const ctx = context();
  await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 9 * GIB });
  const done = await ctx.jobs.settled("gemma4:e4b");
  expect(done.state).toBe("done");
  expect(done.attempts).toBe(2);
  expect(done.completedBytes).toBe(1000);
});

test("a connection that keeps dropping fails with its progress kept, and a retry resumes", async () => {
  mode = "drop-always";
  const ctx = context();
  await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 9 * GIB });
  const failed = await ctx.jobs.settled("gemma4:e4b");
  expect(failed.state).toBe("failed");
  expect(failed.attempts).toBe(3);
  expect(failed.completedBytes).toBe(600);
  expect(failed.error).toContain("try again");

  mode = "ok";
  await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 9 * GIB });
  expect((await ctx.jobs.settled("gemma4:e4b")).state).toBe("done");
});

test("an error from Ollama fails at once", async () => {
  mode = "error";
  const ctx = context();
  await call(ctx, "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 9 * GIB });
  const failed = await ctx.jobs.settled("gemma4:e4b");
  expect(failed.state).toBe("failed");
  expect(failed.attempts).toBe(1);
  expect(failed.error).toContain("does not exist");
});

test("a model already pulled is done without downloading", async () => {
  tags = ["gemma4:e4b"];
  const r = await call(context(), "POST", "/onboarding/pull", { model: "gemma4:e4b", confirmedBytes: 9 * GIB });
  expect(r.status).toBe(200);
  expect(r.body.state).toBe("done");
  expect(pulls).toBe(0);
});

// ── The model becomes a Brain ──

test("/onboarding/use writes the Ollama Brain and tells the server", async () => {
  let offered: string | undefined;
  const ctx = context({}, (m) => (offered = m));
  const r = await call(ctx, "POST", "/onboarding/use", { model: "gemma4:e4b" });
  expect(r.status).toBe(200);
  expect(offered).toBe("gemma4:e4b");
  const env = readFileSync(ctx.envFile, "utf8");
  expect(env).toContain("BRAIN_CHOICES=ollama");
  expect(env).toContain("OLLAMA_MODEL=gemma4:e4b");
  expect(tierOf("gemma4:e4b")?.download).toBe("~6.6 GB");
});

test("other paths are not onboarding's", async () => {
  expect(await handleOnboarding(new Request("http://computer/chat"), context())).toBeNull();
});
