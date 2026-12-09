// Local model setup (ticket #29): the model picked from the machine's memory, the
// .env it writes, and the health check against a stub of Ollama's API. No Ollama,
// no download: every URL is 127.0.0.1. Run with `bun test` from ClaudeVision/server.
import { afterAll, beforeEach, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import { checkOllama, detectVramGb, pickModel, RED_JPEG, withOllama } from "../src/ollama-setup";

const SCRIPT = join(import.meta.dir, "..", "src", "ollama-setup.ts");

// ── RAM / GPU to model ──

test("Apple Silicon picks by unified memory", () => {
  const mac = (ramGb: number) => pickModel({ platform: "darwin", arch: "arm64", ramGb }).model;
  expect(mac(8)).toBe("gemma4:e2b");
  expect(mac(15.9)).toBe("gemma4:e2b");
  expect(mac(16)).toBe("gemma4:e4b");
  expect(mac(24)).toBe("gemma4:e4b");
  expect(mac(32)).toBe("gemma4:26b");
  expect(mac(128)).toBe("gemma4:26b");
});

test("A graphics card picks by its memory, whatever the RAM", () => {
  const win = (ramGb: number, vramGb: number) => pickModel({ platform: "win32", arch: "x64", ramGb, vramGb }).model;
  expect(win(16, 8)).toBe("gemma4:e2b");
  expect(win(16, 12)).toBe("gemma4:e4b");
  expect(win(32, 16)).toBe("gemma4:e4b");
  expect(win(32, 24)).toBe("gemma4:26b");
  expect(win(64, 6)).toBe("gemma4:e2b");
});

test("No usable card: RAM decides, capped for the CPU", () => {
  const cpu = (ramGb: number, vramGb?: number) => pickModel({ platform: "win32", arch: "x64", ramGb, vramGb });
  expect(cpu(8).model).toBe("gemma4:e2b");
  expect(cpu(16).model).toBe("gemma4:e4b");
  expect(cpu(64).model).toBe("gemma4:e4b");
  expect(cpu(64, 4).model).toBe("gemma4:e4b"); // a 4 GB card is ignored
  expect(cpu(64).why).toContain("CPU");
  // An Intel Mac has no GPU Ollama uses either.
  expect(pickModel({ platform: "darwin", arch: "x64", ramGb: 64 }).model).toBe("gemma4:e4b");
});

test("Graphics memory is read from nvidia-smi, else from the Windows registry", () => {
  const nvidia = (cmd: string[]) => (cmd[0] === "nvidia-smi" ? "8192\n24576\n" : undefined);
  expect(detectVramGb("win32", nvidia)).toBe(24);
  expect(detectVramGb("linux", nvidia)).toBe(24);
  const amd = (cmd: string[]) => (cmd[0] === "powershell" ? "17163091968\r\n" : undefined);
  expect(detectVramGb("win32", amd)).toBeCloseTo(15.98, 1);
  expect(detectVramGb("linux", amd)).toBeUndefined();
  expect(detectVramGb("win32", () => undefined)).toBeUndefined();
  expect(detectVramGb("darwin", nvidia)).toBeUndefined(); // never probed on a Mac
});

test("`pick` dry run prints the model and why, with no detection", () => {
  const p = Bun.spawnSync([process.execPath, SCRIPT, "pick", "--ram-gb", "16", "--platform", "darwin", "--arch", "arm64"]);
  expect(p.exitCode).toBe(0);
  const [model, why] = p.stdout.toString().trim().split("\t");
  expect(model).toBe("gemma4:e4b");
  expect(why).toContain("16 GB");
});

// ── server/.env ──

test(".env: adds ollama to BRAIN_CHOICES and sets OLLAMA_MODEL, keeping the rest", () => {
  const before = "ANTHROPIC_API_KEY=sk-ant-real-key-123\nPORT=18790\nBRAIN_CHOICES=gemini\nGEMINI_API_KEY=x\n";
  const after = withOllama(before, "gemma4:e4b");
  expect(after).toBe(
    "ANTHROPIC_API_KEY=sk-ant-real-key-123\nPORT=18790\nBRAIN_CHOICES=gemini,ollama\nGEMINI_API_KEY=x\nOLLAMA_MODEL=gemma4:e4b\n"
  );
  // Running setup again changes nothing but the model.
  expect(withOllama(after, "gemma4:e4b")).toBe(after);
  expect(withOllama(after, "gemma4:26b")).toContain("OLLAMA_MODEL=gemma4:26b\n");
  expect(withOllama(after, "gemma4:26b").match(/^BRAIN_CHOICES=.*$/m)?.[0]).toBe("BRAIN_CHOICES=gemini,ollama");
});

test(".env: Ollama answers first when no Claude key is set", () => {
  expect(withOllama("", "gemma4:e2b")).toBe("BRAIN_CHOICES=ollama\nOLLAMA_MODEL=gemma4:e2b\nBRAIN=ollama\n");
  expect(withOllama("ANTHROPIC_API_KEY=sk-ant-...\nPORT=18790\n", "gemma4:e2b")).toContain("BRAIN=ollama\n");
  // A BRAIN already chosen is kept.
  expect(withOllama("BRAIN=gemini\nGEMINI_API_KEY=x\n", "gemma4:e2b")).not.toContain("BRAIN=ollama");
});

test("`env --dry-run` prints the file and writes nothing", () => {
  const dir = mkdtempSync(join(tmpdir(), "ollama-env-"));
  try {
    const file = join(dir, ".env");
    writeFileSync(file, "PORT=18790\n");
    const p = Bun.spawnSync([process.execPath, SCRIPT, "env", "--file", file, "--model", "gemma4:e2b", "--dry-run"]);
    expect(p.exitCode).toBe(0);
    expect(p.stdout.toString()).toContain("OLLAMA_MODEL=gemma4:e2b");
    expect(readFileSync(file, "utf8")).toBe("PORT=18790\n");
    const w = Bun.spawnSync([process.execPath, SCRIPT, "env", "--file", file, "--model", "gemma4:e2b"]);
    expect(w.exitCode).toBe(0);
    expect(readFileSync(file, "utf8")).toContain("BRAIN_CHOICES=ollama\n");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

// ── Health check against a stub of Ollama ──

type Json = Record<string, any>;
const stubState = {
  models: [] as string[],
  capabilities: [] as string[],
  answer: "Red",
  chats: [] as Json[],
};
const stub = Bun.serve({
  port: 0,
  async fetch(req) {
    const url = new URL(req.url);
    if (url.pathname === "/api/tags") {
      return Response.json({ models: stubState.models.map((name) => ({ name, model: name })) });
    }
    if (url.pathname === "/api/show") {
      return Response.json({ capabilities: stubState.capabilities });
    }
    if (url.pathname === "/v1/chat/completions") {
      const body = (await req.json()) as Json;
      stubState.chats.push(body);
      return Response.json({
        id: "chatcmpl-stub",
        object: "chat.completion",
        model: body.model,
        choices: [{ index: 0, message: { role: "assistant", content: stubState.answer }, finish_reason: "stop" }],
      });
    }
    return new Response("not found", { status: 404 });
  },
});
const BASE = `http://127.0.0.1:${stub.port}`;
afterAll(() => stub.stop(true));
beforeEach(() => {
  stubState.models = ["gemma4:e4b"];
  stubState.capabilities = ["completion", "vision"];
  stubState.answer = "Red";
  stubState.chats = [];
});

test("health: reachable, pulled, vision, answers the picture through the Brain", async () => {
  const r = await checkOllama("gemma4:e4b", BASE);
  expect(r).toMatchObject({ reachable: true, pulled: true, vision: true, ok: true, answer: "Red" });
  expect(r.lines.at(-1)).toContain("saw red");
  // The request is the one the ollama Brain sends: model and the Frame as an image_url.
  const sent = stubState.chats[0];
  expect(sent.model).toBe("gemma4:e4b");
  const user = sent.messages.find((m: Json) => m.role === "user");
  expect(user.content[0].image_url.url).toBe(`data:image/jpeg;base64,${RED_JPEG}`);
  expect(sent.tools).toBeUndefined();
});

test("health: Ollama not running", async () => {
  const r = await checkOllama("gemma4:e4b", "http://127.0.0.1:9");
  expect(r).toMatchObject({ reachable: false, ok: false });
  expect(r.lines[0]).toContain("not reachable");
});

test("health: model not pulled, and `latest` matches a bare name", async () => {
  stubState.models = ["llama3.2:latest"];
  const r = await checkOllama("gemma4:e4b", BASE);
  expect(r).toMatchObject({ reachable: true, pulled: false, ok: false });
  expect(r.lines.at(-1)).toContain("ollama pull gemma4:e4b");
  stubState.models = ["gemma4:latest"];
  stubState.capabilities = ["completion", "vision"];
  expect((await checkOllama("gemma4", BASE)).pulled).toBe(true);
});

test("health: a text-only model fails on vision and is never asked the picture", async () => {
  stubState.capabilities = ["completion", "tools"];
  const r = await checkOllama("gemma4:e4b", BASE);
  expect(r).toMatchObject({ reachable: true, pulled: true, vision: false, ok: false });
  expect(r.lines.at(-1)).toContain("no vision");
  expect(stubState.chats).toHaveLength(0);
});

test("health: an empty answer fails; a wrong colour still passes", async () => {
  stubState.answer = "";
  expect((await checkOllama("gemma4:e4b", BASE)).ok).toBe(false);
  stubState.answer = "Blue";
  const r = await checkOllama("gemma4:e4b", BASE);
  expect(r.ok).toBe(true);
  expect(r.lines.at(-1)).toContain("expected red");
});

test("`check` exits 0 when healthy, 1 when not", async () => {
  const run = (model: string) =>
    Bun.spawn([process.execPath, SCRIPT, "check", "--model", model, "--base-url", BASE], { stdout: "pipe" });
  const good = run("gemma4:e4b");
  expect(await good.exited).toBe(0);
  expect(await new Response(good.stdout).text()).toContain("answered the picture");
  const bad = run("not-pulled:1b");
  expect(await bad.exited).toBe(1);
});
