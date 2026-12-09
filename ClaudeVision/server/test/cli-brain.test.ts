// The subscription CLI Brains (spec #25, ticket #28), tested from outside: the
// real gateway runs with BRAIN=codex or BRAIN=gemini-cli and finds fake `codex`
// and `gemini` executables first on PATH (test/fixtures/fake-cli.ts). The fakes
// record how they were called and print canned JSONL; no real CLI or model runs.
// Run with `bun test` from ClaudeVision/server.
import { afterAll, beforeAll, beforeEach, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import type { Subprocess } from "bun";

const GATEWAY_ENTRY = join(import.meta.dir, "..", "src", "index.ts");
const FAKE_CLI = join(import.meta.dir, "fixtures", "fake-cli.ts");
const FAKE_MCP = join(import.meta.dir, "fixtures", "fake-mcp.ts");
const FRAME = Buffer.from("frame bytes").toString("base64");
const FRAME2 = Buffer.from("other frame bytes").toString("base64");

type Json = Record<string, any>;

let tempDir: string;
let logPath: string;
let modePath: string;
let baseEnv: Record<string, string>;
const gateways: Subprocess[] = [];

function freePort(): number {
  const probe = Bun.serve({ port: 0, fetch: () => new Response() });
  const p = probe.port;
  probe.stop(true);
  return p;
}

async function startGateway(env: Record<string, string>): Promise<string> {
  const port = freePort();
  const proc = Bun.spawn([process.execPath, GATEWAY_ENTRY], {
    cwd: tempDir,
    env: { ...baseEnv, ...env, PORT: String(port) },
    stdout: "ignore",
    stderr: "ignore",
  });
  gateways.push(proc);
  const base = `http://127.0.0.1:${port}`;
  const end = Date.now() + 20_000;
  while (Date.now() < end) {
    try {
      if ((await fetch(`${base}/health`)).ok) return base;
    } catch {}
    await Bun.sleep(50);
  }
  throw new Error(`gateway not healthy at ${base}`);
}

async function call(base: string, path: string, body?: Json): Promise<{ status: number; body: Json }> {
  const res = await fetch(`${base}${path}`, {
    method: body ? "POST" : "GET",
    headers: { "content-type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, body: await res.json() };
}

const chat = (base: string, body: Json) => call(base, "/chat", body);

/** The calls the fake CLIs recorded since the last reset. */
function calls(): Json[] {
  if (!existsSync(logPath)) return [];
  return readFileSync(logPath, "utf-8").trim().split("\n").filter(Boolean).map((l) => JSON.parse(l));
}

function mode(m: string): void {
  writeFileSync(modePath, m);
}

let codex: string;
let gemini: string;

beforeAll(async () => {
  tempDir = mkdtempSync(join(tmpdir(), "visionclaude-cli-brain-test-"));
  logPath = join(tempDir, "calls.jsonl");
  modePath = join(tempDir, "mode");
  const bin = join(tempDir, "bin");
  mkdirSync(bin);
  for (const [exe, flavour] of [["codex", "codex"], ["gemini", "gemini"]]) {
    const path = join(bin, exe);
    writeFileSync(path, `#!/bin/sh\nexec "${process.execPath}" "${FAKE_CLI}" ${flavour} "$@"\n`);
    chmodSync(path, 0o755);
  }
  const mcpConfig = join(tempDir, "mcp.json");
  writeFileSync(mcpConfig, JSON.stringify({ mcpServers: { fake: { command: process.execPath, args: [FAKE_MCP] } } }));

  baseEnv = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined) continue;
    if (/^(ANTHROPIC_|OPENAI_|GEMINI_|OLLAMA_|LMSTUDIO_|CODEX_|BRAIN)/.test(k) || k === "GATEWAY_API_KEY") continue;
    baseEnv[k] = v;
  }
  Object.assign(baseEnv, {
    HOME: tempDir,
    USERPROFILE: tempDir,
    APPDATA: tempDir,
    XDG_CONFIG_HOME: tempDir,
    MCP_CONFIG_PATH: mcpConfig,
    PATH: `${bin}:${process.env.PATH}`,
    FAKE_CLI_LOG: logPath,
    FAKE_CLI_MODE: modePath,
  });

  [codex, gemini] = await Promise.all([
    startGateway({ BRAIN: "codex" }),
    startGateway({ BRAIN: "gemini-cli", BRAIN_MODEL: "gemini-test-model", BRAIN_CHOICES: "codex" }),
  ]);
}, 60_000);

afterAll(async () => {
  for (const g of gateways) g.kill();
  await Promise.all(gateways.map((g) => g.exited));
  if (tempDir) rmSync(tempDir, { recursive: true, force: true });
});

beforeEach(() => {
  rmSync(logPath, { force: true });
  mode("ok");
});

test("codex: a Frame goes as -i <file>, the prompt on stdin, the gateway's MCP servers as -c", async () => {
  const { status, body } = await chat(codex, { text: "what is this?", images: [FRAME] });
  expect(status).toBe(200);
  expect(body.brain).toBe("codex");
  expect(body.text).toBe("codex says: what is this?");

  const [c] = calls();
  expect(c.args.slice(0, 3)).toEqual(["exec", "--json", "--skip-git-repo-check"]);
  expect(c.args).not.toContain("resume");
  expect(c.args).not.toContain("-m"); // no model set: the CLI's own default
  expect(c.args.at(-1)).toBe("-");
  expect(c.frames).toEqual([FRAME]);
  expect(c.stdin).toContain("AI vision assistant"); // the system prompt starts the session
  expect(c.stdin.trim().endsWith("what is this?")).toBe(true);
  expect(c.args).toContain(`mcp_servers.fake.command=${JSON.stringify(process.execPath)}`);
  expect(c.args).toContain(`mcp_servers.fake.args=[${JSON.stringify(FAKE_MCP)}]`);

  // The Frame files are gone once the run ends.
  expect(existsSync(c.framePaths[0])).toBe(false);
});

test("codex: the next Utterance resumes the same CLI session, with only its new Frame", async () => {
  const first = await chat(codex, { text: "first", images: [FRAME] });
  const thread = calls()[0].args; // no resume on the first call
  expect(thread).not.toContain("resume");

  const second = await chat(codex, { text: "second", images: [FRAME, FRAME2], conversation_id: first.body.conversation_id });
  expect(second.status).toBe(200);
  const [, c2] = calls();
  const r = c2.args.indexOf("resume");
  expect(r).toBeGreaterThan(0);
  expect(c2.args[r + 1]).toMatch(/^thread-/);
  expect(c2.args.slice(r + 2)).toEqual(["-i", c2.framePaths[0], "-"]);
  expect(c2.frames).toEqual([FRAME2]); // the Frame already sent is not sent again
  expect(c2.stdin).not.toContain("AI vision assistant"); // the CLI session already has it
  expect(c2.stdin.trim()).toBe("second");

  // Another conversation starts its own CLI session.
  await chat(codex, { text: "elsewhere" });
  expect(calls()[2].args).not.toContain("resume");
});

test("codex: tool calls the CLI made show in tool_calls", async () => {
  mode("tool");
  const { status, body } = await chat(codex, { text: "echo hi" });
  expect(status).toBe(200);
  expect(body.tool_calls).toEqual([
    { name: "echo", result: { content: [{ type: "text", text: "echoed: hi" }], structured_content: null } },
  ]);
});

test("codex: signed out, or out of plan limits, answers 502 fallback", async () => {
  mode("logged-out");
  const out = await chat(codex, { text: "hi" });
  expect(out.status).toBe(502);
  expect(out.body.fallback).toBe(true);
  expect(out.body.brain).toBe("codex");
  expect(out.body.error).toContain("Not logged in");
  expect(out.body.error).toContain("codex login");

  mode("failed");
  const failed = await chat(codex, { text: "hi" });
  expect(failed.status).toBe(502);
  expect(failed.body.fallback).toBe(true);
  expect(failed.body.error).toContain("usage limit reached");
});

test("a CLI that is not installed answers 502 fallback", async () => {
  const missing = await startGateway({ BRAIN: "codex", BRAIN_COMMAND: join(tempDir, "no-such-codex") });
  const { status, body } = await chat(missing, { text: "hi" });
  expect(status).toBe(502);
  expect(body.fallback).toBe(true);
  expect(body.error).toContain("not installed");
}, 30_000);

test("gemini-cli: Frames as @files in its folder, MCP servers in .gemini/settings.json, session resumed", async () => {
  const first = await chat(gemini, { text: "what is this?", images: [FRAME] });
  expect(first.status).toBe(200);
  expect(first.body.brain).toBe("gemini-cli");
  expect(first.body.text).toBe("gemini says hi");

  const [c1] = calls();
  expect(c1.args).toEqual(["--output-format", "stream-json", "--skip-trust", "-m", "gemini-test-model"]);
  expect(c1.frames).toEqual([FRAME]);
  expect(c1.stdin).toContain("AI vision assistant");
  expect(c1.stdin).toMatch(/what is this\?\n\n@frames-\S+\/frame-1\.jpg/);
  expect(c1.settings.mcpServers.fake).toEqual({ command: process.execPath, args: [FAKE_MCP], trust: true });

  const second = await chat(gemini, { text: "and now?", conversation_id: first.body.conversation_id });
  expect(second.status).toBe(200);
  const [, c2] = calls();
  expect(c2.args.slice(-2)).toEqual(["--resume", expect.stringMatching(/^session-/)]);
  expect(c2.cwd).toBe(c1.cwd); // Gemini keeps sessions per folder
  expect(c2.stdin.trim()).toBe("and now?");
});

test("gemini-cli: tool calls show, and a failed run answers 502 fallback", async () => {
  mode("tool");
  const ok = await chat(gemini, { text: "echo hi" });
  expect(ok.body.tool_calls).toEqual([{ name: "echo", result: "echoed: hi" }]);

  mode("failed");
  const failed = await chat(gemini, { text: "hi" });
  expect(failed.status).toBe(502);
  expect(failed.body.fallback).toBe(true);
  expect(failed.body.brain).toBe("gemini-cli");
  expect(failed.body.error).toContain("quota exhausted");
});

test("BRAIN_CHOICES: switching to codex mid-conversation hands it the conversation so far", async () => {
  const listed = await call(gemini, "/config");
  expect(listed.body.brains.map((b: Json) => b.name)).toEqual(["gemini-cli", "codex"]);
  expect(listed.body.brains[1]).toEqual({ name: "codex", vision: true, tools: true, local: false });

  const first = await chat(gemini, { text: "remember the word kiwi" });
  await call(gemini, "/config", { brain: "codex" });
  try {
    const next = await chat(gemini, { text: "which word?", conversation_id: first.body.conversation_id });
    expect(next.body.brain).toBe("codex");
    const c = calls().at(-1)!;
    expect(c.flavour).toBe("codex");
    expect(c.args).not.toContain("-m"); // codex keeps its own (empty) model, not gemini's
    expect(c.stdin).toContain("User: remember the word kiwi\nYou: gemini says hi");
  } finally {
    await call(gemini, "/config", { brain: "gemini-cli" });
  }
});
