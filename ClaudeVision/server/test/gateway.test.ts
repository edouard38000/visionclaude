// The gateway's outside interface (spec #25, ticket #26). Starts the real
// gateway (src/index.ts) on a free port against a local stub of the Anthropic
// Messages API and a fake MCP server, and talks to it only over HTTP. No paid
// call: the API key is a dummy and ANTHROPIC_BASE_URL points at the stub.
// HOME and the working directory are a temp dir, so no real config, .env or
// skills are read. Run with `bun test` from ClaudeVision/server.
import { afterAll, beforeAll, beforeEach, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import type { Subprocess } from "bun";

const MODEL = "stub-model-1";
const GATEWAY_ENTRY = join(import.meta.dir, "..", "src", "index.ts");
const FRAME_A = Buffer.from("frame A bytes").toString("base64");
const FRAME_B = Buffer.from("frame B bytes").toString("base64");

type Json = Record<string, any>;
type StubReply = { status?: number; body: Json };

/** Every request body the stub received, in order. */
const requests: Json[] = [];
/** Scripted replies, used first-in first-out; when empty the stub says "stub reply". */
const script: StubReply[] = [];

let stub: ReturnType<typeof Bun.serve>;
let gateway: Subprocess;
let tempDir: string;
let base: string;
/** The environment the gateway runs with (no real keys, temp HOME). */
let gatewayEnv: Record<string, string>;

function textMessage(text: string): Json {
  return {
    id: "msg_stub",
    type: "message",
    role: "assistant",
    model: MODEL,
    content: [{ type: "text", text }],
    stop_reason: "end_turn",
    stop_sequence: null,
    usage: { input_tokens: 1, output_tokens: 1 },
  };
}

function freePort(): number {
  const probe = Bun.serve({ port: 0, fetch: () => new Response() });
  const p = probe.port;
  probe.stop(true);
  return p;
}

async function waitForHealth(url: string, ms = 20_000): Promise<void> {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    try {
      if ((await fetch(url)).ok) return;
    } catch {}
    await Bun.sleep(50);
  }
  throw new Error(`gateway not healthy at ${url} after ${ms}ms`);
}

async function chat(body: Json): Promise<{ status: number; body: Json }> {
  const res = await fetch(`${base}/chat`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  return { status: res.status, body: await res.json() };
}

/** Content blocks of the last message the gateway sent to the API. */
function lastUserContent(req: Json): Json[] {
  const last = req.messages[req.messages.length - 1];
  expect(last.role).toBe("user");
  return last.content;
}

beforeAll(async () => {
  stub = Bun.serve({
    port: 0,
    async fetch(req) {
      const url = new URL(req.url);
      if (req.method !== "POST" || url.pathname !== "/v1/messages") {
        return new Response("not found", { status: 404 });
      }
      requests.push(await req.json());
      const next = script.shift() ?? { body: textMessage("stub reply") };
      return Response.json(next.body, { status: next.status ?? 200 });
    },
  });

  tempDir = mkdtempSync(join(tmpdir(), "visionclaude-gateway-test-"));
  const mcpConfig = join(tempDir, "mcp.json");
  writeFileSync(
    mcpConfig,
    JSON.stringify({
      mcpServers: {
        fake: {
          command: process.execPath,
          args: [join(import.meta.dir, "fixtures", "fake-mcp.ts")],
        },
      },
    })
  );

  const port = freePort();
  base = `http://127.0.0.1:${port}`;
  const env: Record<string, string> = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined) continue;
    if (/^(ANTHROPIC_|OPENAI_|GEMINI_|OLLAMA_|LMSTUDIO_|CODEX_|BRAIN|CLAUDE_MODEL|ONBOARDING_)/.test(k) || k === "GATEWAY_API_KEY") continue;
    env[k] = v;
  }
  Object.assign(env, {
    HOME: tempDir,
    USERPROFILE: tempDir,
    APPDATA: tempDir,
    XDG_CONFIG_HOME: tempDir,
    PORT: String(port),
    MCP_CONFIG_PATH: mcpConfig,
    CLAUDE_MODEL: MODEL,
    ANTHROPIC_API_KEY: "test-key-not-real",
    ANTHROPIC_BASE_URL: `http://127.0.0.1:${stub.port}`,
    OLLAMA_HOST_URL: "http://127.0.0.1:9", // onboarding (#35): no real Ollama
  });

  gatewayEnv = env;
  gateway = Bun.spawn([process.execPath, GATEWAY_ENTRY], {
    cwd: tempDir,
    env,
    stdout: "ignore",
    stderr: "ignore",
  });
  await waitForHealth(`${base}/health`);
});

afterAll(async () => {
  gateway?.kill();
  await gateway?.exited;
  stub?.stop(true);
  if (tempDir) rmSync(tempDir, { recursive: true, force: true });
});

beforeEach(() => {
  requests.length = 0;
  script.length = 0;
});

test("/health reports ok and the MCP server's tools", async () => {
  const res = await fetch(`${base}/health`);
  expect(res.status).toBe(200);
  const body = await res.json();
  expect(body.status).toBe("ok");
  expect(body.mcp).toEqual({
    servers: [{ name: "fake", toolCount: 1, type: "stdio" }],
    totalTools: 1,
  });
  expect(body.skills).toEqual({ count: 0, loaded: [] });
  expect(typeof body.conversations).toBe("number");
});

test("/config reads and updates the model, and /chat uses it", async () => {
  const before = await (await fetch(`${base}/config`)).json();
  expect(Object.keys(before).sort()).toEqual(["brain", "brains", "maxTokens", "model", "systemPrompt"]);
  expect(before.brain).toBe("anthropic");
  expect(before.brains).toEqual([{ name: "anthropic", vision: true, tools: true, local: false }]);
  expect(before.model).toBe(MODEL);
  expect(before.maxTokens).toBe(4096);
  expect(before.systemPrompt).toContain("AI vision assistant");

  const res = await fetch(`${base}/config`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ model: "stub-model-2", max_tokens: 123 }),
  });
  const updated = await res.json();
  expect(updated.updated).toEqual(["model", "maxTokens"]);
  expect(updated.config).toEqual({ ...before, model: "stub-model-2", maxTokens: 123 });

  await chat({ text: "which model?" });
  expect(requests[0].model).toBe("stub-model-2");
  expect(requests[0].max_tokens).toBe(123);

  await fetch(`${base}/config`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ model: MODEL, max_tokens: 4096 }),
  });
  expect(await (await fetch(`${base}/config`)).json()).toEqual(before);
});

test("/chat without Frames sends the text, the system prompt and the MCP tools", async () => {
  const { status, body } = await chat({ text: "hello there" });
  expect(status).toBe(200);
  expect(body.text).toBe("stub reply");
  expect(body.tool_calls).toEqual([]);
  expect(typeof body.conversation_id).toBe("string");

  expect(requests).toHaveLength(1);
  const req = requests[0];
  expect(req.model).toBe(MODEL);
  expect(req.max_tokens).toBe(4096);
  expect(req.system).toContain("AI vision assistant");
  expect(req.tools).toEqual([
    {
      name: "echo",
      description: "Echoes the text back.",
      input_schema: {
        type: "object",
        properties: { text: { type: "string" } },
        required: ["text"],
      },
    },
  ]);
  expect(req.messages).toEqual([
    { role: "user", content: [{ type: "text", text: "hello there" }] },
  ]);
});

test("/chat with Frames sends each new Frame once per conversation", async () => {
  const image = (data: string) => ({
    type: "image",
    source: { type: "base64", media_type: "image/jpeg", data },
  });

  // First message: the Frame goes before the text.
  const first = await chat({ text: "what is this?", images: [FRAME_A, FRAME_A] });
  expect(first.status).toBe(200);
  const id = first.body.conversation_id;
  expect(lastUserContent(requests[0])).toEqual([
    image(FRAME_A),
    { type: "text", text: "what is this?" },
  ]);

  // Same Frame again: not resent, the history carries it.
  const second = await chat({ text: "and now?", images: [FRAME_A], conversation_id: id });
  expect(second.body.conversation_id).toBe(id);
  expect(requests[1].messages).toEqual([
    { role: "user", content: [image(FRAME_A), { type: "text", text: "what is this?" }] },
    { role: "assistant", content: "stub reply" },
    { role: "user", content: [{ type: "text", text: "and now?" }] },
  ]);

  // Only an unchanged Frame and no text: the gateway says so.
  await chat({ text: "", images: [FRAME_A], conversation_id: id });
  expect(lastUserContent(requests[2])).toEqual([{ type: "text", text: "(no new Frame)" }]);

  // A new Frame is sent; the old one is not.
  await chat({ text: "", images: [FRAME_A, FRAME_B], conversation_id: id });
  expect(lastUserContent(requests[3])).toEqual([image(FRAME_B)]);

  // Another conversation has not seen Frame A.
  await chat({ text: "hi", images: [FRAME_A] });
  expect(lastUserContent(requests[4])).toEqual([image(FRAME_A), { type: "text", text: "hi" }]);
});

test("a Frame is sent again when the API call failed", async () => {
  script.push({
    status: 400,
    body: { type: "error", error: { type: "invalid_request_error", message: "stub failure" } },
  });
  const failed = await chat({ text: "look", images: [FRAME_B], conversation_id: "retry-conv" });
  expect(failed.status).toBe(500);
  expect(failed.body.error).toContain("stub failure");

  const retried = await chat({ text: "look", images: [FRAME_B], conversation_id: "retry-conv" });
  expect(retried.status).toBe(200);
  expect(requests[1].messages).toEqual([
    {
      role: "user",
      content: [
        { type: "image", source: { type: "base64", media_type: "image/jpeg", data: FRAME_B } },
        { type: "text", text: "look" },
      ],
    },
  ]);
});

test("/chat runs a tool call through the MCP server and returns the final text", async () => {
  script.push({
    body: {
      ...textMessage(""),
      content: [
        { type: "text", text: "Let me echo that." },
        { type: "tool_use", id: "toolu_1", name: "echo", input: { text: "hi" } },
      ],
      stop_reason: "tool_use",
    },
  });
  script.push({ body: textMessage("The tool said hi.") });

  const { status, body } = await chat({ text: "echo hi" });
  expect(status).toBe(200);
  expect(body.text).toBe("The tool said hi.");
  const toolResult = { content: [{ type: "text", text: "echoed: hi" }] };
  expect(body.tool_calls).toEqual([{ name: "echo", result: toolResult }]);

  expect(requests).toHaveLength(2);
  expect(requests[1].messages).toEqual([
    { role: "user", content: [{ type: "text", text: "echo hi" }] },
    {
      role: "assistant",
      content: [
        { type: "text", text: "Let me echo that." },
        { type: "tool_use", id: "toolu_1", name: "echo", input: { text: "hi" } },
      ],
    },
    {
      role: "user",
      content: [
        { type: "tool_result", tool_use_id: "toolu_1", content: JSON.stringify(toolResult) },
      ],
    },
  ]);

  // The history keeps only the question and the final text.
  await chat({ text: "again", conversation_id: body.conversation_id });
  expect(requests[2].messages).toEqual([
    { role: "user", content: [{ type: "text", text: "echo hi" }] },
    { role: "assistant", content: "The tool said hi." },
    { role: "user", content: [{ type: "text", text: "again" }] },
  ]);
});

test("/chat with neither text nor Frames is refused", async () => {
  const { status, body } = await chat({ text: "" });
  expect(status).toBe(400);
  expect(body.error).toBe("Must provide text or images");
  expect(requests).toHaveLength(0);
});

test("BRAIN picks the Brain; an unknown one stops the gateway at startup", async () => {
  const proc = Bun.spawn([process.execPath, GATEWAY_ENTRY], {
    cwd: tempDir,
    env: { ...gatewayEnv, PORT: String(freePort()), BRAIN: "no-such-brain" },
    stdout: "ignore",
    stderr: "pipe",
  });
  const killer = setTimeout(() => proc.kill(), 15_000);
  const code = await proc.exited;
  clearTimeout(killer);
  expect(code).toBe(1);
  const stderr = await new Response(proc.stderr).text();
  expect(stderr).toContain('Unknown BRAIN "no-such-brain"');
  expect(stderr).toContain("Known Brains: anthropic");
});

test("with GATEWAY_API_KEY set, only a request that sends the key is answered, in either header", async () => {
  const KEY = "made-up-gateway-key";
  const port = freePort();
  const locked = Bun.spawn([process.execPath, GATEWAY_ENTRY], {
    cwd: tempDir,
    env: { ...gatewayEnv, PORT: String(port), GATEWAY_API_KEY: KEY },
    stdout: "ignore",
    stderr: "ignore",
  });
  const config = async (headers: Record<string, string>) => {
    const res = await fetch(`http://127.0.0.1:${port}/config`, { headers });
    return { status: res.status, body: (await res.json()) as Json };
  };
  try {
    await waitForHealth(`http://127.0.0.1:${port}/health`); // needs no key

    const refusal = await config({});
    expect(refusal.status).toBe(401);
    expect(await config({ "x-gateway-key": "wrong" })).toEqual(refusal);
    expect(await config({ authorization: "Bearer wrong" })).toEqual(refusal);

    expect((await config({ "x-gateway-key": KEY })).status).toBe(200);
    expect((await config({ authorization: `Bearer ${KEY}` })).status).toBe(200);
    // Something between the phone and the gateway may use Authorization for itself.
    expect((await config({ "x-gateway-key": KEY, authorization: "Basic cHJveHk=" })).status).toBe(200);
  } finally {
    locked.kill();
    await locked.exited;
  }
}, 30_000);

// ── First-run onboarding (#35) ──

test("/onboarding/specs reports the computer and the model the table picks", async () => {
  const res = await fetch(`${base}/onboarding/specs`);
  expect(res.status).toBe(200);
  const specs = (await res.json()) as Json;
  expect(specs.platform).toBe(process.platform);
  expect(specs.ramGb).toBeGreaterThan(0);
  expect(specs.ollama.running).toBe(false);
  expect(specs.setupCommand).toContain("setup");
});

test("/onboarding/pull refuses until Ollama runs, and /onboarding/use offers the Ollama Brain live", async () => {
  const pull = await fetch(`${base}/onboarding/pull`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ model: "gemma4:e2b", confirmedBytes: 10 * 1024 ** 3 }),
  });
  expect(pull.status).toBe(503);
  expect(((await pull.json()) as Json).step).toBe("ollama");

  const use = await fetch(`${base}/onboarding/use`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ model: "gemma4:e2b" }),
  });
  expect(use.status).toBe(200);
  const config = (await (await fetch(`${base}/config`)).json()) as Json;
  expect(config.brains.map((b: Json) => b.name)).toContain("ollama");
  expect(config.brains.find((b: Json) => b.name === "ollama").local).toBe(true);
  expect(readFileSync(join(tempDir, ".env"), "utf8")).toContain("OLLAMA_MODEL=gemma4:e2b");
});
