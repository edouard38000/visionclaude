// The setup scripts, without running the installer: functions cut out of
// ClaudeVision/setup.sh, and the short setup.sh of the top folder in front of a
// stand-in. Run with `bun test` from ClaudeVision/server.
import { expect, test } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";

const ROOT = join(import.meta.dir, "..", "..", "..");
const SETUP = readFileSync(join(ROOT, "ClaudeVision", "setup.sh"), "utf8");

/** These functions of setup.sh and nothing else of it, so that a test can never start an installation. */
function cut(...names: string[]): string {
  return names.map((name) => SETUP.match(new RegExp(`^${name}\\(\\) \\{(.*\\}|\\n[\\s\\S]*?\\n\\})$`, "m"))![0]).join("\n");
}

/** What a caller gets from `key=$(prompt_secret …)` when somebody types `typed`, and what they see. */
function askForKey(typed: string): { key: string; screen: string } {
  const run = Bun.spawnSync(
    ["bash", "-c", `${cut("prompt_secret")}\nkey=$(prompt_secret "Enter your key:")\nprintf %s "$key"`],
    { stdin: Buffer.from(`${typed}\n`) }
  );
  return { key: run.stdout.toString(), screen: run.stderr.toString() };
}

test("setup.sh saves exactly the key that was typed, and its question stays on the screen", () => {
  const { key, screen } = askForKey("made-up-key-123");
  expect(key).toBe("made-up-key-123");
  expect(screen).toContain("Enter your key:");
});

test("setup.sh can tell that no key was typed", () => {
  expect(askForKey("").key).toBe("");
});

/** The API key step of setup.sh in a folder with this server/.env, `typed` being the answers. */
function apiKeyStep(env: string | undefined, typed: string): { env: string; screen: string } {
  const dir = mkdtempSync(join(tmpdir(), "visionclaude-setup-test-"));
  try {
    const file = join(dir, "server", ".env");
    mkdirSync(join(dir, "server"));
    if (env !== undefined) writeFileSync(file, env);

    const step = cut("print_step", "print_ok", "print_fail", "print_warn", "prompt_confirm", "prompt_secret", "configure_api_key");
    const run = Bun.spawnSync(["bash", "-c", `set -e\n${step}\nSCRIPT_DIR=$1\nconfigure_api_key`, "setup.sh", dir], {
      stdin: Buffer.from(typed),
      env: { PATH: process.env.PATH }, // never the API key of this computer
    });
    expect(run.exitCode).toBe(0);
    return { env: readFileSync(file, "utf8"), screen: run.stdout.toString() + run.stderr.toString() };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test("a first run of setup.sh saves the API key and the port", () => {
  const { env } = apiKeyStep(undefined, "sk-ant-made-up-key\n");
  expect(env.trim().split("\n").sort()).toEqual(["ANTHROPIC_API_KEY=sk-ant-made-up-key", "PORT=18790"]);
});

test("a new API key leaves every other line of server/.env alone", () => {
  // Without its GATEWAY_API_KEY, the gateway answers anyone on the network.
  const others = ["PORT=18791", "", "# Living room", "GATEWAY_API_KEY=made-up-gateway-key", "BRAIN=ollama", ""];
  const { env } = apiKeyStep(["ANTHROPIC_API_KEY=sk-ant-made-up-old-key", ...others].join("\n"), "n\nsk-ant-made-up-new-key\n");
  const isKey = (line: string) => line.startsWith("ANTHROPIC_API_KEY=");
  expect(env.split("\n").filter((line) => !isKey(line))).toEqual(others);
  expect(env.split("\n").filter(isKey)).toEqual(["ANTHROPIC_API_KEY=sk-ant-made-up-new-key"]);
});

test("setup.sh offers to keep a saved API key, but not what an older setup.sh saved instead of it", () => {
  const good = 'ANTHROPIC_API_KEY="sk-ant-made-up-key"\n';
  const kept = apiKeyStep(good, "\n");
  expect(kept.screen).toContain("Keep this API key?");
  expect(kept.env).toBe(good);

  // Its own question, with the key on the next line.
  const broken = "ANTHROPIC_API_KEY=  ▸ Enter your Anthropic API key: \nsk-ant-made-up-old-key\nPORT=18790\n";
  const asked = apiKeyStep(broken, "sk-ant-made-up-new-key\n");
  expect(asked.screen).not.toContain("Keep this API key?");
  expect(asked.env).toContain("ANTHROPIC_API_KEY=sk-ant-made-up-new-key\n");
});

test("the ElevenLabs step says where the key goes and asks for nothing", () => {
  const step = cut("print_step", "print_ok", "print_dim", "prompt_confirm", "prompt_secret", "configure_elevenlabs");
  const run = Bun.spawnSync(["bash", "-c", `set -e\n${step}\nconfigure_elevenlabs\ncat`], { stdin: Buffer.from("not read\n") });
  expect(run.stdout.toString()).toContain("Settings → Voice → ElevenLabs Key");
  expect(run.stdout.toString()).toEndWith("not read\n");
});

test("setup.sh of the top folder starts the one in ClaudeVision with the same arguments", () => {
  const dir = mkdtempSync(join(tmpdir(), "visionclaude-setup-test-"));
  try {
    // A copy in front of a stand-in, so that this can never start an installation.
    copyFileSync(join(ROOT, "setup.sh"), join(dir, "setup.sh"));
    mkdirSync(join(dir, "ClaudeVision"));
    const installer = join(dir, "ClaudeVision", "setup.sh");
    writeFileSync(installer, `printf '%s\\n' "$0" "$@"\nexit 3\n`);

    const run = Bun.spawnSync([join(dir, "setup.sh"), "--ollama-only", "two words"], { cwd: tmpdir() });
    expect(run.stdout.toString()).toBe(`${installer}\n--ollama-only\ntwo words\n`);
    expect(run.exitCode).toBe(3);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
