// The Ollama Brain's lines in server/.env, written by the setup scripts (#29,
// through ollama-setup.ts `env`) and by the app's onboarding (#35). No imports:
// the channel server loads it too.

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
