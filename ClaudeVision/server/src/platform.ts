// Paths that differ by OS, so the gateway runs on Windows and Linux as well as
// macOS (spec #2, #11).
import { homedir } from "os";
import path from "path";

/**
 * Where Claude Desktop keeps its config (and its `mcpServers`) on `platform`:
 * macOS ~/Library/Application Support/Claude, Windows %APPDATA%\Claude,
 * Linux $XDG_CONFIG_HOME/Claude (default ~/.config/Claude).
 */
export function claudeDesktopConfigPath(
  platform: NodeJS.Platform = process.platform,
  env: NodeJS.ProcessEnv = process.env,
  home: string = homedir()
): string {
  if (platform === "win32") {
    const appData = env.APPDATA || path.win32.join(home, "AppData", "Roaming");
    return path.win32.join(appData, "Claude", "claude_desktop_config.json");
  }
  if (platform === "darwin") {
    return path.posix.join(home, "Library", "Application Support", "Claude", "claude_desktop_config.json");
  }
  const config = env.XDG_CONFIG_HOME || path.posix.join(home, ".config");
  return path.posix.join(config, "Claude", "claude_desktop_config.json");
}
