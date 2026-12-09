// A stand-in for the `codex` and `gemini` CLIs in the CLI Brain tests. It
// records how it was called (arguments, folder, stdin, the Frames it was given)
// as one JSON line in $FAKE_CLI_LOG, then answers as the real CLI would, from
// the mode in $FAKE_CLI_MODE: ok, tool, logged-out, failed. Never calls a model.
import { appendFileSync, existsSync, readFileSync } from "fs";
import { join } from "path";

const flavour = process.argv[2]; // "codex" | "gemini"
const args = process.argv.slice(3);
const stdin = readFileSync(0, "utf-8");
const mode = existsSync(process.env.FAKE_CLI_MODE!) ? readFileSync(process.env.FAKE_CLI_MODE!, "utf-8").trim() : "ok";

// Frames: codex gets `-i <path>`; gemini gets `@<relative path>` in the prompt.
const framePaths =
  flavour === "codex"
    ? args.flatMap((a, i) => (args[i - 1] === "-i" ? [a] : []))
    : [...stdin.matchAll(/@(\S+\.jpg)/g)].map((m) => join(process.cwd(), m[1]));
const frames = framePaths.map((p) => (existsSync(p) ? readFileSync(p).toString("base64") : null));
const settingsPath = join(process.cwd(), ".gemini", "settings.json");
const settings = existsSync(settingsPath) ? JSON.parse(readFileSync(settingsPath, "utf-8")) : null;

appendFileSync(
  process.env.FAKE_CLI_LOG!,
  JSON.stringify({ flavour, args, cwd: process.cwd(), stdin, framePaths, frames, settings }) + "\n"
);

const out = (ev: object) => process.stdout.write(JSON.stringify(ev) + "\n");

if (mode === "logged-out") {
  process.stderr.write(flavour === "codex" ? "Error: Not logged in. Run `codex login`.\n" : "Please set an Auth method.\n");
  process.exit(1);
}

if (flavour === "codex") {
  const r = args.indexOf("resume");
  const thread = r >= 0 ? args[r + 1] : `thread-${Date.now()}`;
  out({ type: "thread.started", thread_id: thread });
  out({ type: "turn.started" });
  if (mode === "failed") {
    out({ type: "turn.failed", error: { message: "usage limit reached" } });
    process.exit(1);
  }
  if (mode === "tool") {
    out({
      type: "item.completed",
      item: { id: "item_1", type: "mcp_tool_call", server: "fake", tool: "echo", arguments: { text: "hi" }, result: { content: [{ type: "text", text: "echoed: hi" }], structured_content: null }, status: "completed" },
    });
  }
  out({ type: "item.completed", item: { id: "item_2", type: "agent_message", text: `codex says: ${stdin.trim().split("\n").pop()}` } });
  out({ type: "turn.completed", usage: { input_tokens: 1, cached_input_tokens: 0, output_tokens: 1, reasoning_output_tokens: 0 } });
} else {
  const r = args.indexOf("--resume");
  const session = r >= 0 ? args[r + 1] : `session-${Date.now()}`;
  const ts = new Date().toISOString();
  out({ type: "init", timestamp: ts, session_id: session, model: "fake" });
  out({ type: "message", timestamp: ts, role: "user", content: stdin });
  if (mode === "failed") {
    out({ type: "result", timestamp: ts, status: "error", error: { type: "QuotaError", message: "quota exhausted" } });
    process.exit(1);
  }
  if (mode === "tool") {
    out({ type: "tool_use", timestamp: ts, tool_name: "echo", tool_id: "t1", parameters: { text: "hi" } });
    out({ type: "tool_result", timestamp: ts, tool_id: "t1", status: "success", output: "echoed: hi" });
  }
  out({ type: "message", timestamp: ts, role: "assistant", content: "gemini ", delta: true });
  out({ type: "message", timestamp: ts, role: "assistant", content: "says hi", delta: true });
  out({ type: "result", timestamp: ts, status: "success", stats: {} });
}
