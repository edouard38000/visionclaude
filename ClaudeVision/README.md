<h1 align="center">
<pre>
<span style="color:#FF9500">██╗   ██╗██╗███████╗██╗ ██████╗ ███╗   ██╗</span>
<span style="color:#FF9500">██║   ██║██║██╔════╝██║██╔═══██╗████╗  ██║</span>
<span style="color:#CC7700">██║   ██║██║███████╗██║██║   ██║██╔██╗ ██║</span>
<span style="color:#CC7700">╚██╗ ██╔╝██║╚════██║██║██║   ██║██║╚██╗██║</span>
<span style="color:#FFB74D"> ╚████╔╝ ██║███████║██║╚██████╔╝██║ ╚████║</span>
<span style="color:#FFB74D">  ╚═══╝  ╚═╝╚══════╝╚═╝ ╚═════╝ ╚═╝  ╚═══╝</span>

<span style="color:#FF9500"> ██████╗██╗      █████╗ ██╗   ██╗██████╗ ███████╗</span>
<span style="color:#FF9500">██╔════╝██║     ██╔══██╗██║   ██║██╔══██╗██╔════╝</span>
<span style="color:#CC7700">██║     ██║     ███████║██║   ██║██║  ██║█████╗  </span>
<span style="color:#CC7700">██║     ██║     ██╔══██║██║   ██║██║  ██║██╔══╝  </span>
<span style="color:#FFB74D">╚██████╗███████╗██║  ██║╚██████╔╝██████╔╝███████╗</span>
<span style="color:#FFB74D"> ╚═════╝╚══════╝╚═╝  ╚═╝ ╚═════╝ ╚═════╝ ╚══════╝</span>
</pre>
</h1>

<p align="center">
<b>Let Claude see the world through your eyes</b><br>
<sub>Built by <a href="https://github.com/mrdulasolutions">@mrdulasolutions</a></sub>
</p>

<p align="center">
<img src="https://img.shields.io/badge/Channel_Mode-Claude_Code_Direct-FF9500?style=flat-square&logo=anthropic&logoColor=white" />
<img src="https://img.shields.io/badge/iPhone-1080p_@_30fps-FF9500?style=flat-square&logo=apple&logoColor=white" />
<img src="https://img.shields.io/badge/Ray--Ban_Meta-720p_@_30fps-FF9500?style=flat-square&logo=meta&logoColor=white" />
<img src="https://img.shields.io/badge/TTS-ElevenLabs_Flash-FF9500?style=flat-square" />
</p>

---

**VisionClaude** turns your iPhone or Meta Ray-Ban Smart Glasses into Claude's eyes and ears. Your phone connects directly to your Claude Code session — speak naturally, and Claude sees what you see, responds with voice, and uses ALL your MCP tools and skills.

```
iPhone/Glasses  ──→  Channel Plugin  ──→  Claude Code (Opus)
  (camera+voice)     (WebSocket)          ALL your MCP tools
                                          ALL your skills
                                          Full Cowork session
```

## Quick Start (5 minutes)

### What You Need

| Requirement | How to Get It |
|---|---|
| macOS 13+ (or Windows 10/11, [community-tested](#windows-community-tested)) | You probably have this |
| Node.js 18+ | `brew install node` |
| Bun | `curl -fsSL https://bun.sh/install \| bash` |
| Xcode 15+ | Mac App Store |
| iPhone (iOS 17+) | Physical device, USB cable |
| Claude Code CLI | `npm install -g @anthropic-ai/claude-code` |

### Step 1: Clone and Setup

```bash
git clone https://github.com/edouard38000/visionclaude.git
cd visionclaude/ClaudeVision
./setup.sh
```

The interactive installer handles dependencies, API keys, and Xcode project generation:

<p align="center">
<img src="ClaudeVision/docs/images/setup-screenshot.png" alt="VisionClaude Setup" width="500" />
</p>

### Step 2: Start the Channel

Add VisionClaude as an MCP server in your project's `.mcp.json`:

```json
{
  "mcpServers": {
    "visionclaude": {
      "command": "bun",
      "args": ["run", "/path/to/visionclaude/ClaudeVision/channel/server.ts"]
    }
  }
}
```

Then launch Claude Code with the channel enabled:

```bash
claude --dangerously-load-development-channels "server:visionclaude"
```

### Step 3: Get Your Token

Open the dashboard in your browser:

```
http://localhost:18790
```

You'll see your **Channel Token**, your **Mac's IP address**, and copy buttons for both. The dashboard also lets you send messages to your phone, configure ElevenLabs TTS, and monitor activity.

### Step 4: Connect Your Phone

Open the VisionClaude app on your iPhone, go to **Settings**, and enter:

| Setting | Value |
|---|---|
| **Address** | Your Mac's IP (shown on dashboard), or its Tailscale https address ([away from home](#use-it-away-from-home-tailscale)) |
| **Port** | `18790` |
| **Channel Token** | Copy from dashboard |

Tap **Connect**. You should see a green status indicator — you're now talking directly to your Claude Code session.

### Step 5: Start Talking

Point your camera at something and say *"What am I looking at?"* — Claude describes it. Say *"Email this to my team"* — Claude uses your email MCP tool. Every tool and skill in your Cowork session is available through voice.

### Use it away from home (Tailscale)

[Tailscale](https://tailscale.com/download) lets the phone reach your computer from anywhere, on mobile data too, over an https address that only your own devices can open.

1. Install Tailscale on the computer and on the iPhone, and sign in to the same account on both.
2. On the computer, with the channel running, publish its port to your tailnet:
   ```bash
   tailscale serve --bg 18790
   ```
   It prints an address like `https://my-mac.tailnet-name.ts.net` (the first time, it may ask you to turn on HTTPS for your tailnet in the Tailscale admin page). `tailscale serve status` shows it again; `tailscale serve --https=443 off` stops it.

   On a Mac with the Tailscale app from tailscale.com, a `tailscale` command that crashes with "bundleIdentifier is unknown" is a link to the app's binary: run it by its full path instead, `/Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg 18790`.
3. In the iOS app → Settings, paste that whole `https://…ts.net` address into **Address**. The port comes with it, so **Port** is ignored. Keep the same **Channel Token**.

The app then talks https and wss for everything (messages, Frames, the Reply voice). A bare name or IP in **Address** still connects the old way, on your Wi-Fi with **Port**.

**Use the https address, not the Tailscale IP.** iOS lets the app use plain http only on the local network (a `.local` name or a `192.168…`, `10…` or `172.16–31…` IP). A Tailscale IP (`100.x.y.z`) or a `…ts.net` name typed without `https://` gets blocked: the chat may still connect, but Frames and the Reply voice never reach the computer. Settings shows a warning under **Address** when this happens.

### Windows (community-tested)

> **Community-tested.** The computer side (channel server + Claude Code, or the gateway) runs on Windows 10/11, but the maintainer tests on macOS only. Reports and fixes are welcome.

The iOS app is still built with Xcode on a Mac; only the computer it talks to can be a Windows PC.

**Setup.** In PowerShell, from the `ClaudeVision` folder:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

It does the same steps as `setup.sh` (dependencies through `winget`/npm, Bun, Claude Code, `.mcp.json`, optional gateway build and `start.ps1`).

**Connect by Tailscale name or IP, not `.local`.** Windows doesn't answer `.local` names the way a Mac does, so give the phone your PC's [Tailscale](https://tailscale.com/download) address instead:

1. Install Tailscale on the PC and on the iPhone, signed in to the same account.
2. On the PC, run `tailscale serve --bg 18790` ([as above](#use-it-away-from-home-tailscale)). It prints an `https://my-pc.tailnet-name.ts.net` address.
3. In the iOS app → Settings, set **Address** to that whole `https://` address and paste the **Channel Token** from the dashboard. A plain `100.x.y.z` IP doesn't work: iOS blocks plain http to it.
4. If Windows Firewall asks whether Bun may use the network, allow it.

**What differs from macOS:**

| Feature | Windows |
|---|---|
| Dashboard opens by itself | Yes (`start`); on Linux `xdg-open` |
| "Send Setup Info" by iMessage | No: needs macOS Messages; copy the token and host by hand |
| Gateway MCP servers | Read from `%APPDATA%\Claude\claude_desktop_config.json` |

The Windows fixes are ported from the [Quentin1312](https://github.com/Quentin1312/visionclaude) and [giovan-o](https://github.com/giovan-o/visionclaude) forks.

---

## Features

### Vision
- **iPhone camera** — 1920x1080 (1080p) @ 30fps, continuous autofocus
- **Meta Ray-Ban glasses** — 1280x720 (720p) @ 30fps via DAT SDK
- High-performance `CADisplayLink` renderer (smooth video, not snapshots)
- 85% JPEG quality for accurate text/brand/object identification

### Voice
- **STT**: Apple Speech Recognition (on-device, privacy-first)
- **TTS**: ElevenLabs Eleven v4 Turbo (then Flash v2.5), streamed so the Reply voice starts while the rest is still arriving, or Apple TTS fallback
- Tap-to-interrupt: stop Claude mid-sentence
- Bluetooth mic routing for hands-free glasses operation
- Configurable from the web dashboard or iOS app settings

### Channel Dashboard (http://localhost:18790)

<p align="center">
<img src="ClaudeVision/docs/images/dashboard-screenshot.png" alt="VisionClaude Dashboard" width="500" />
</p>

- Retro terminal UI with live status monitoring
- Auto-detects and displays your Mac's IP
- One-click copy for token, IP, and all settings
- Send messages to your phone from your Mac
- Configure ElevenLabs API key directly
- Activity log showing all inbound/outbound messages
- Live client connection count

### Look: Claude sees only when it needs to
- Your words reach Claude without a picture. When a question needs sight, Claude calls the `look` tool, which asks the phone for a fresh Frame and returns it as an image (`detail: "high"` gives a larger Frame for reading small text).
- A Frame Claude already saw is never sent again: a second look with nothing new says so instead.
- Fallback: set `VISIONCLAUDE_FRAME_WITH_UTTERANCE=1` (environment or `~/.claude/channels/visionclaude/.env`) to send the newest Frame with every Utterance, still never twice.
- The look pattern comes from [evalstate/mcp-webcam](https://github.com/evalstate/mcp-webcam) (MIT).

### Security
- **Shared secret token** — auto-generated, required for all connections
- Token stored at `~/.claude/channels/visionclaude/.channel-token` (owner-only permissions)
- Pictures from the phone stay on your computer for 7 days, in `~/.claude/channels/visionclaude/inbox`, then the channel deletes them. It only deletes names that start with `frame-`: pictures from older versions don't, so they stay until you delete them yourself
- Health endpoint is public; everything else requires auth
- The dashboard (`/`), `/token` and `/local-ip` answer only a browser on the computer itself, at `http://localhost:18790`. They refuse (403) any other peer, any Host other than `localhost`, `127.0.0.1` or `[::1]`, and any request carrying a proxy header (`X-Forwarded-For`, `Forwarded`, `Tailscale-User-Login`…). Tailscale Serve connects from 127.0.0.1 for a remote device, so its requests are refused too: the token never reaches the tailnet or the LAN. The phone never needs these routes; it uses the token you pasted into Settings.
- Override with `VISIONCLAUDE_TOKEN=your-custom-token` env var

### Auto-Approve Permissions

By default, Claude Code prompts for approval on every action from the phone. Choose your comfort level:

**Replies only** (safest) — add to `.claude/settings.local.json`:
```json
{
  "permissions": {
    "allow": [
      "mcp__visionclaude__reply",
      "mcp__visionclaude__edit_message",
      "mcp__visionclaude__look",
      "Read(~/.claude/channels/visionclaude/**)"
    ]
  }
}
```

**All VisionClaude tools** (convenient):
```bash
claude --dangerously-load-development-channels "server:visionclaude" \
  --allowedTools "mcp__visionclaude__*"
```

**Full hands-free** (use with care — skips ALL prompts):
```bash
claude --dangerously-load-development-channels "server:visionclaude" \
  --permission-mode bypassPermissions
```

---

## Gateway Mode (Alternative)

If you don't use Claude Code, the standalone gateway server works with just an Anthropic API key:

```bash
cd ClaudeVision/server
cp .env.example .env        # Add your ANTHROPIC_API_KEY
npm install && npm run build && npm start
```

Gateway Mode auto-discovers MCP servers from your Claude Desktop config and skills from your local repos. It uses the Claude API directly instead of going through Claude Code.

### Adding MCP Servers (Gateway Mode)

Edit `~/Library/Application Support/Claude/claude_desktop_config.json`:

**Local server:**
```json
{
  "mcpServers": {
    "slack": {
      "command": "npx",
      "args": ["-y", "@anthropic/mcp-slack"],
      "env": { "SLACK_BOT_TOKEN": "xoxb-your-token" }
    }
  }
}
```

**Remote server:**
```json
{
  "mcpServers": {
    "paysponge": {
      "url": "https://api.wallet.paysponge.com/mcp",
      "headers": { "Authorization": "Bearer your-api-key" }
    }
  }
}
```

Restart the gateway after changes: `lsof -ti:18790 | xargs kill -9 && npm start`

---

## Meta Ray-Ban Glasses

1. Install **Meta AI** app → pair glasses via Bluetooth
2. **Verify your identity** (required by Meta since 9 Dec 2026, before Developer Mode works). Sign in to the [Wearables Developer Center](https://wearables.developer.meta.com/) with a Managed Meta Account (work.meta.com). Go to **Team → Verification → Verify my identity**. Persona runs the check: a photo ID and a selfie. It usually takes a few minutes. See Meta's [identity verification guide](https://wearables.developer.meta.com/docs/develop/verification/identity/).
3. **Connect your Meta account**: in the Developer Center, go to **Team → Members**. On your own row, under **Meta account**, click **Connect**. Enter the email of the Meta account signed in to the Meta AI app (the one paired with your glasses), then click **Get link**. Open the link while logged in to that account and accept. Your row then shows **Connected**. See Meta's [onboarding guide](https://wearables.developer.meta.com/docs/develop/dat/onboarding-and-organization-management/).
4. **Developer Mode**: Meta AI → Settings → your glasses → Developer Mode → ON
5. Restart glasses (hold button 15s to power off, press to power on)
6. Register at [developers.meta.com](https://developers.meta.com): Create app → Wearables → iOS config (Team ID + Bundle ID `com.claudevision.app`) → create version → assign to release channel
7. In VisionClaude: Settings → **Connect Glasses via Meta AI** → Approve
8. Switch camera source to **Meta Ray-Ban**

If the app says the glasses need an update, it means the glasses' own software, not the Meta AI app: Meta AI → Devices → your glasses → Settings → software update.

The DAT SDK is included via SPM from [facebook/meta-wearables-dat-ios](https://github.com/facebook/meta-wearables-dat-ios).

By using the Wearables Device Access Toolkit, you agree to the [Meta Wearables Developer Terms](https://wearables.developer.meta.com/terms) and [Acceptable Use Policy](https://wearables.developer.meta.com/acceptable-use-policy).

---

## ElevenLabs Voices

Configure via the web dashboard (http://localhost:18790) or iOS app Settings.

| Voice | Style | Gender |
|---|---|---|
| Rachel | Calm & warm | Female |
| Drew | Well-rounded | Male |
| Clyde | Deep & strong | Male |
| Paul | Ground news | Male |
| Domi | Assertive | Female |
| Dave | British conversational | Male |
| Fin | Irish | Male |
| Sarah | Soft & young | Female |
| Antoni | Well-rounded | Male |
| Elli | Young & emotional | Female |

In channel mode the server streams the Reply voice from ElevenLabs' stream endpoint and the phone plays it as it arrives. Set these in `~/.claude/channels/visionclaude/.env`:

| Setting | Default | What it does |
|---|---|---|
| `ELEVENLABS_VOICE_ID` | Charlotte (`XB0fDUnXU5powFXDhCwa`) | The Reply voice |
| `ELEVENLABS_MODEL` | `eleven_v4_turbo` | First model tried |
| `ELEVENLABS_FALLBACK_MODEL` | `eleven_flash_v2_5` | Tried when the first fails; if both fail the phone uses its own voice |

---

## Architecture

```
ClaudeVision/
├── channel/                    # Channel Mode (recommended)
│   ├── server.ts               # MCP channel + WebSocket + dashboard
│   ├── status.html             # Retro web dashboard
│   └── package.json
├── server/                     # Gateway Mode (standalone alternative)
│   ├── src/
│   │   ├── index.ts            # Express + branded ASCII console
│   │   ├── brain.ts            # Brain interface (BRAIN picks the adapter)
│   │   ├── brains/anthropic.ts # Claude API + vision + tool loop
│   │   ├── mcp-manager.ts      # MCP server lifecycle (stdio + remote)
│   │   ├── ollama-setup.ts     # Local model: pick, .env, health check (setup scripts)
│   │   ├── skill-loader.ts     # SKILL.md auto-discovery
│   │   └── routes/             # REST endpoints
│   └── skills/                 # Built-in skills
├── ios/                        # iOS app (Swift/SwiftUI)
│   ├── Models/                 # Config, API types
│   ├── Services/               # Camera, speech, Ray-Ban, bridge
│   ├── ViewModels/             # Session orchestrator
│   └── Views/                  # UI (Apple HIG design)
├── setup.sh                    # Interactive installer
├── LICENSE                     # MIT
├── CONTRIBUTING.md
└── CODE_OF_CONDUCT.md
```

---

## License

MIT

## Disclaimer

This project is not affiliated with, endorsed by, or officially connected to Anthropic, PBC, Meta Platforms, Inc., or ElevenLabs, Inc. Claude is a trademark of Anthropic. Meta, Ray-Ban, and the Meta Wearables Device Access Toolkit are trademarks of Meta Platforms, Inc. ElevenLabs is a trademark of ElevenLabs, Inc.

---

<p align="center">
Built by <a href="https://github.com/mrdulasolutions">@mrdulasolutions</a>
</p>
