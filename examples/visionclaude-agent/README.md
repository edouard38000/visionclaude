# Messages helpers for the glasses agent

Two small scripts that let the Claude Code session behind your glasses read and send iMessages on your Mac.

| Script | What it does |
| --- | --- |
| `bin/imessages-from "<phone or Apple ID>" [N]` | Prints the last N messages (default 15) with one person, oldest first. Read-only: it opens `~/Library/Messages/chat.db` in read-only mode. |
| `bin/imessage "<phone or Apple ID>" "<text>"` | Sends one iMessage through the Messages app with AppleScript. |

## Setup

1. Copy the folder where your agent runs, for example `~/VisionClaude-agent/bin/`.
2. Reading needs **Full Disk Access** for the app that runs Claude Code (Terminal, iTerm or the Claude app): System Settings > Privacy & Security > Full Disk Access.
3. Sending asks once for permission to control Messages: allow it.
4. Test both on yourself first:

```bash
bin/imessages-from "+15551234567" 5
bin/imessage "+15551234567" "test from my glasses agent"
```

## Telling the agent about them

Add a short section to the agent's `CLAUDE.md` that names the scripts, who may be texted, and that a text is sent only when you ask for it out loud. Phone numbers go in international form (`+32…`, `+1…`).
