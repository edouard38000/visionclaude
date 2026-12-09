// Gateway platform paths (#11). Run with `bun test` from ClaudeVision/server.
import { expect, test } from "bun:test";
import { claudeDesktopConfigPath } from "../src/platform";

test("Claude Desktop config path per platform", () => {
  expect(claudeDesktopConfigPath("darwin", {}, "/Users/me")).toBe(
    "/Users/me/Library/Application Support/Claude/claude_desktop_config.json"
  );
  expect(claudeDesktopConfigPath("win32", { APPDATA: "C:\\Users\\me\\AppData\\Roaming" }, "C:\\Users\\me")).toBe(
    "C:\\Users\\me\\AppData\\Roaming\\Claude\\claude_desktop_config.json"
  );
  expect(claudeDesktopConfigPath("win32", {}, "C:\\Users\\me")).toBe(
    "C:\\Users\\me\\AppData\\Roaming\\Claude\\claude_desktop_config.json"
  );
  expect(claudeDesktopConfigPath("linux", {}, "/home/me")).toBe("/home/me/.config/Claude/claude_desktop_config.json");
  expect(claudeDesktopConfigPath("linux", { XDG_CONFIG_HOME: "/xdg" }, "/home/me")).toBe(
    "/xdg/Claude/claude_desktop_config.json"
  );
});
