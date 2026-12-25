// The setup scripts, without running the installer: one function cut out of
// ClaudeVision/setup.sh, and the short setup.sh of the top folder in front of a
// stand-in. Run with `bun test` from ClaudeVision/server.
import { expect, test } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";

const ROOT = join(import.meta.dir, "..", "..", "..");

/** What a caller gets from `key=$(prompt_secret …)` when somebody types `typed`, and what they see. */
function askForKey(typed: string): { key: string; screen: string } {
  const setup = readFileSync(join(ROOT, "ClaudeVision", "setup.sh"), "utf8");
  const promptSecret = setup.match(/^prompt_secret\(\) \{\n[\s\S]*?\n\}$/m)![0];
  const run = Bun.spawnSync(
    ["bash", "-c", `${promptSecret}\nkey=$(prompt_secret "Enter your key:")\nprintf %s "$key"`],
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
