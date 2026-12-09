// The OpenAI-compatible Brain (spec #25, ticket #27), tested from outside: the
// real gateway runs with BRAIN=openai-compatible against a local stub of the
// Chat Completions API and the fake MCP server, and is driven over HTTP only.
// No paid or network call: every base URL is 127.0.0.1 and every key a dummy.
// Run with `bun test` from ClaudeVision/server.
import { afterAll, beforeAll, beforeEach, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";
import type { Subprocess } from "bun";

const MODEL = "stub-oai-model";
const GATEWAY_ENTRY = join(import.meta.dir, "..", "src", "index.ts");
const FRAME = Buffer.from("frame bytes").toString("base64");

type Json = Record<string, any>;

const requests: Json[] = [];
const script: { status?: number; body: Json }[] = [];
const authHeaders: (string | null)[] = [];

let stub: ReturnType<typeof Bun.serve>;
let tempDir: string;
let baseEnv: Record<string, string>;
const gateways: Subprocess[] = [];

function completion(message: Json): Json {
  return {
    id: "chatcmpl-stub",
    object: "chat.completion",
    model: MODEL,
    choices: [{ index: 0, message: { role: "assistant", ...message }, finish_reason: "stop" }],
  };
}

function freePort(): number {
  const probe = Bun.serve({ port: 0, fetch: () => new Response() });
  const p = probe.port;
  probe.stop(true);
  return p;
}

/** Starts a gateway with `env` on top of the test environment; returns its base URL. */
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

async function chat(base: string, body: Json): Promise<{ status: number; body: Json }> {
  const res = await fetch(`${base}/chat`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  return { status: res.status, body: await res.json() };
}

/** Runs the gateway with `env` until it exits; returns its exit code and stderr. */
async function startupFailure(env: Record<string, string>): Promise<{ code: number; stderr: string }> {
  const proc = Bun.spawn([process.execPath, GATEWAY_ENTRY], {
    cwd: tempDir,
    env: { ...baseEnv, ...env, PORT: String(freePort()) },
    stdout: "ignore",
    stderr: "pipe",
  });
  const killer = setTimeout(() => proc.kill(), 15_000);
  const code = await proc.exited;
  clearTimeout(killer);
  return { code, stderr: await new Response(proc.stderr).text() };
}

let gateway: string;

beforeAll(async () => {
  stub = Bun.serve({
    port: 0,
    async fetch(req) {
      const url = new URL(req.url);
      if (req.method !== "POST" || url.pathname !== "/v1/chat/completions") {
        return new Response("not found", { status: 404 });
      }
      requests.push(await req.json());
      authHeaders.push(req.headers.get("authorization"));
      const next = script.shift() ?? { body: completion({ content: "stub reply" }) };
      return Response.json(next.body, { status: next.status ?? 200 });
    },
  });

  tempDir = mkdtempSync(join(tmpdir(), "visionclaude-openai-brain-test-"));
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

  baseEnv = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined) continue;
    if (/^(ANTHROPIC_|OPENAI_|GEMINI_|OLLAMA_|LMSTUDIO_|BRAIN)/.test(k) || k === "GATEWAY_API_KEY") continue;
    baseEnv[k] = v;
  }
  Object.assign(baseEnv, {
    HOME: tempDir,
    USERPROFILE: tempDir,
    APPDATA: tempDir,
    XDG_CONFIG_HOME: tempDir,
    MCP_CONFIG_PATH: mcpConfig,
    BRAIN: "openai-compatible",
    BRAIN_BASE_URL: `http://127.0.0.1:${stub.port}/v1/`,
    BRAIN_MODEL: MODEL,
    BRAIN_API_KEY: "test-key-not-real",
  });

  gateway = await startGateway({});
});

afterAll(async () => {
  for (const g of gateways) g.kill();
  await Promise.all(gateways.map((g) => g.exited));
  stub?.stop(true);
  if (tempDir) rmSync(tempDir, { recursive: true, force: true });
});

beforeEach(() => {
  requests.length = 0;
  script.length = 0;
  authHeaders.length = 0;
});

test("a Frame goes as an image_url data URI, with the system prompt and the MCP tools", async () => {
  const { status, body } = await chat(gateway, { text: "what is this?", images: [FRAME] });
  expect(status).toBe(200);
  expect(body.text).toBe("stub reply");
  expect(body.brain).toBe("openai-compatible");
  expect(body.frames_skipped).toBeUndefined();

  expect(requests).toHaveLength(1);
  const req = requests[0];
  expect(authHeaders[0]).toBe("Bearer test-key-not-real");
  expect(req.model).toBe(MODEL);
  expect(req.max_tokens).toBe(4096);
  expect(req.messages[0].role).toBe("system");
  expect(req.messages[0].content).toContain("AI vision assistant");
  expect(req.messages[1]).toEqual({
    role: "user",
    content: [
      { type: "image_url", image_url: { url: `data:image/jpeg;base64,${FRAME}` } },
      { type: "text", text: "what is this?" },
    ],
  });
  expect(req.tools).toHaveLength(1);
  expect(req.tools[0].type).toBe("function");
  expect(req.tools[0].function.name).toBe("echo");
  expect(req.tools[0].function.parameters.type).toBe("object");
});

test("a tool call runs through the MCP server and its result goes back as a tool message", async () => {
  const call = { id: "call_1", type: "function", function: { name: "echo", arguments: '{"text":"hi"}' } };
  script.push({ body: completion({ content: null, tool_calls: [call] }) });
  script.push({ body: completion({ content: "The tool said hi." }) });

  const { status, body } = await chat(gateway, { text: "echo hi" });
  expect(status).toBe(200);
  expect(body.text).toBe("The tool said hi.");
  const toolResult = { content: [{ type: "text", text: "echoed: hi" }] };
  expect(body.tool_calls).toEqual([{ name: "echo", result: toolResult }]);

  expect(requests).toHaveLength(2);
  expect(requests[1].messages.slice(1)).toEqual([
    { role: "user", content: "echo hi" },
    { role: "assistant", content: null, tool_calls: [call] },
    { role: "tool", tool_call_id: "call_1", content: JSON.stringify(toolResult) },
  ]);

  // The history keeps only the question and the final text.
  await chat(gateway, { text: "again", conversation_id: body.conversation_id });
  expect(requests[2].messages.slice(1)).toEqual([
    { role: "user", content: "echo hi" },
    { role: "assistant", content: "The tool said hi." },
    { role: "user", content: "again" },
  ]);
});

test("an endpoint error answers 502 with fallback for the app", async () => {
  script.push({ status: 503, body: { error: { message: "overloaded" } } });
  const failed = await chat(gateway, { text: "look", images: [FRAME] });
  expect(failed.status).toBe(502);
  expect(failed.body.fallback).toBe(true);
  expect(failed.body.brain).toBe("openai-compatible");
  expect(failed.body.error).toContain("HTTP 503");
});

test("an unreachable endpoint answers 502 with fallback instead of hanging", async () => {
  const dead = await startGateway({ BRAIN_BASE_URL: `http://127.0.0.1:${freePort()}/v1` });
  const { status, body } = await chat(dead, { text: "anyone there?" });
  expect(status).toBe(502);
  expect(body.fallback).toBe(true);
  expect(body.error).toContain("cannot reach");
});

test("a text-only model still answers: Frames are skipped and the reply says so", async () => {
  const textOnly = await startGateway({ BRAIN_VISION: "false", BRAIN_TOOLS: "false" });
  const { status, body } = await chat(textOnly, { text: "what is this?", images: [FRAME] });
  expect(status).toBe(200);
  expect(body.text).toBe("stub reply");
  expect(body.frames_skipped).toBe(1);

  const req = requests[0];
  expect(req.messages[1]).toEqual({ role: "user", content: "what is this?" });
  expect(req.tools).toBeUndefined();

  // A Frame with no words still reaches the model as a note it can answer.
  await chat(textOnly, { text: "", images: [Buffer.from("other").toString("base64")] });
  expect(requests[1].messages[1].content).toContain("cannot see pictures");
});

test("presets: OpenAI sends max_completion_tokens; a missing key or model stops startup", async () => {
  const openai = await startGateway({ BRAIN: "openai", BRAIN_API_KEY: "", OPENAI_API_KEY: "sk-test-not-real" });
  await chat(openai, { text: "hi" });
  expect(requests[0].max_completion_tokens).toBe(4096);
  expect(requests[0].max_tokens).toBeUndefined();
  expect(authHeaders[0]).toBe("Bearer sk-test-not-real");

  const noKey = await startupFailure({ BRAIN: "gemini", BRAIN_API_KEY: "" });
  expect(noKey.code).toBe(1);
  expect(noKey.stderr).toContain("BRAIN=gemini needs GEMINI_API_KEY");

  const noModel = await startupFailure({ BRAIN: "ollama", BRAIN_MODEL: "" });
  expect(noModel.code).toBe(1);
  expect(noModel.stderr).toContain("BRAIN=ollama needs BRAIN_MODEL");
});

test("BRAIN_CHOICES: /config lists the offered Brains and switches the answering one", async () => {
  const multi = await startGateway({
    BRAIN_CHOICES: "ollama, gemini, lmstudio",
    OLLAMA_BASE_URL: `http://127.0.0.1:${stub.port}/v1`,
    OLLAMA_MODEL: "local-model",
    OLLAMA_VISION: "false",
    // gemini has no key and lmstudio no model: both are left out, startup goes on.
  });
  const config = async () => (await fetch(`${multi}/config`)).json();
  const post = async (body: Json) => {
    const res = await fetch(`${multi}/config`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
    return { status: res.status, body: await res.json() };
  };

  const before = await config();
  expect(before.brain).toBe("openai-compatible");
  expect(before.model).toBe(MODEL);
  expect(before.brains).toEqual([
    { name: "openai-compatible", vision: true, tools: true, local: true },
    { name: "ollama", vision: false, tools: true, local: true },
  ]);

  const switched = await post({ brain: "Ollama" });
  expect(switched.status).toBe(200);
  expect(switched.body.updated).toEqual(["brain"]);
  expect(switched.body.config.brain).toBe("ollama");
  expect(switched.body.config.model).toBe("local-model");

  const { body } = await chat(multi, { text: "who answers?", images: [FRAME] });
  expect(body.brain).toBe("ollama");
  expect(body.frames_skipped).toBe(1);
  expect(requests[0].model).toBe("local-model");
  // The answering Brain's own key, not BRAIN_API_KEY, which belongs to BRAIN.
  expect(authHeaders[0]).toBeNull();

  const refused = await post({ brain: "gemini" });
  expect(refused.status).toBe(400);
  expect(refused.body.error).toContain("not offered");
  expect((await config()).brain).toBe("ollama");

  await post({ brain: "openai-compatible" });
  expect(await config()).toEqual(before);

  // BRAIN may also be set up under its own name.
  const own = await startGateway({ BRAIN: "ollama", BRAIN_MODEL: "", BRAIN_BASE_URL: "", OLLAMA_MODEL: "own-model", OLLAMA_BASE_URL: `http://127.0.0.1:${stub.port}/v1` });
  requests.length = 0;
  await chat(own, { text: "hi" });
  expect(requests[0].model).toBe("own-model");
});
