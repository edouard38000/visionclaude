<a id="readme-top"></a>

[![Stargazers](https://img.shields.io/github/stars/edouard38000/visionclaude.svg?style=for-the-badge)](https://github.com/edouard38000/visionclaude/stargazers)
[![Forks](https://img.shields.io/github/forks/edouard38000/visionclaude.svg?style=for-the-badge)](https://github.com/edouard38000/visionclaude/network/members)
[![Issues](https://img.shields.io/github/issues/edouard38000/visionclaude.svg?style=for-the-badge)](https://github.com/edouard38000/visionclaude/issues)
[![MIT License](https://img.shields.io/github/license/edouard38000/visionclaude.svg?style=for-the-badge)](LICENSE)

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
<sub>A fork of <a href="https://github.com/mrdulasolutions/visionclaude">mrdulasolutions/visionclaude</a>.
Original project by <a href="https://github.com/mrdulasolutions">@mrdulasolutions</a>, fork by <a href="https://github.com/edouard38000">@edouard38000</a>.</sub>
</p>

<p align="center">
<img src="https://img.shields.io/badge/Channel_Mode-Claude_Code_Direct-FF9500?style=flat-square&logo=anthropic&logoColor=white" />
<img src="https://img.shields.io/badge/iPhone_+_Android-Look_on_demand-FF9500?style=flat-square" />
<img src="https://img.shields.io/badge/Glasses-Meta_·_Mentra_Live_·_Halo-FF9500?style=flat-square&logo=meta&logoColor=white" />
<img src="https://img.shields.io/badge/Brains-Claude_·_OpenAI_·_Gemini_·_Ollama-FF9500?style=flat-square" />
</p>

<p align="center">
<a href="https://github.com/edouard38000/visionclaude/issues/new">Report a bug</a>
&middot;
<a href="https://github.com/edouard38000/visionclaude/issues/new">Request a feature</a>
</p>

<details>
  <summary>Table of Contents</summary>
  <ol>
    <li><a href="#about-the-project">About The Project</a>
      <ul>
        <li><a href="#about-this-fork">About this fork</a></li>
        <li><a href="#built-with">Built With</a></li>
      </ul>
    </li>
    <li><a href="#getting-started">Getting Started</a>
      <ul>
        <li><a href="#prerequisites">Prerequisites</a></li>
        <li><a href="#installation">Installation</a></li>
        <li><a href="#use-it-away-from-home-tailscale">Use it away from home (Tailscale)</a></li>
        <li><a href="#windows-community-tested">Windows</a></li>
      </ul>
    </li>
    <li><a href="#usage">Usage</a>
      <ul>
        <li><a href="#features">Features</a></li>
        <li><a href="#gateway-mode-alternative">Gateway Mode and other Brains</a></li>
        <li><a href="#offline">Offline</a></li>
        <li><a href="#supported-glasses">Supported glasses</a></li>
        <li><a href="#android">Android</a></li>
        <li><a href="#elevenlabs-voices">ElevenLabs Voices</a></li>
        <li><a href="#architecture">Architecture</a></li>
      </ul>
    </li>
    <li><a href="#roadmap">Roadmap</a></li>
    <li><a href="#contributing">Contributing</a></li>
    <li><a href="#license">License</a></li>
    <li><a href="#contact">Contact</a></li>
    <li><a href="#acknowledgments">Acknowledgments</a></li>
  </ol>
</details>

---

## About The Project

**VisionClaude** turns your iPhone or Meta Ray-Ban Smart Glasses into Claude's eyes and ears. Your phone connects directly to your Claude Code session — speak naturally, and Claude sees what you see, responds with voice, and uses ALL your MCP tools and skills.

```
iPhone/Glasses  ──→  Channel Plugin  ──→  Claude Code (Opus)
  (camera+voice)     (WebSocket)          ALL your MCP tools
                                          ALL your skills
                                          Full Cowork session
```

### About this fork

VisionClaude was created by [@mrdulasolutions](https://github.com/mrdulasolutions) ([original repository](https://github.com/mrdulasolutions/visionclaude), MIT). The idea, the channel plugin, the gateway, the iOS app and the dashboard are his work. This fork keeps all of it and adds:

- **Look on demand.** Claude asks the phone for a Frame only when a question needs sight, and never gets the same Frame twice. Frames are prepared on the phone.
- **Streamed Reply voice**, so Claude starts speaking while the rest of the answer is still arriving.
- **Remote use** through Tailscale, over https, on mobile data too.
- **Tighter security.** The token and the dashboard answer only on the computer itself, `/files/` needs the token, and only the Owner is listened to.
- **Windows** on the computer side (community-tested).
- **More Brains** in Gateway Mode: any OpenAI-compatible model, the Codex and Gemini CLIs on your own subscription, a local model with Ollama or LM Studio, a Brain picker with automatic fallback, and a phone-only Brain on the iPhone.
- **Offline use**: on-device speech, the phone's own voice and a local model, over a Wi-Fi with no internet or the phone's hotspot.
- **More glasses** behind one glasses interface: Meta on DAT 1.1 (Ray-Ban Meta, Oakley Meta, Meta Ray-Ban Display), Mentra Live and Brilliant Labs Halo, plus simulated glasses for tests.
- **An Android app** that speaks the same channel protocol.
- **Tests and CI** on every pull request.

Changes worth having upstream are welcome there too; see [Contributing](#contributing).

### Built With

- [Claude Code](https://claude.com/claude-code) channels and the [Model Context Protocol](https://modelcontextprotocol.io)
- [Bun](https://bun.sh) and TypeScript (channel server), Node.js and Express (gateway)
- Swift and SwiftUI (iOS app), Kotlin and Jetpack Compose (Android app)
- [Meta Wearables Device Access Toolkit](https://github.com/facebook/meta-wearables-dat-ios), [MentraBluetoothSDK](https://github.com/Mentra-Community/mentra-bluetooth-sdk-ios), CoreBluetooth
- [ElevenLabs](https://elevenlabs.io) for the Reply voice, [Ollama](https://ollama.com) and MLX for local models

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Getting Started

About 5 minutes on a Mac with an iPhone.

### Prerequisites


| Requirement | How to Get It |
|---|---|
| macOS 13+ (or Windows 10/11, [community-tested](#windows-community-tested)) | You probably have this |
| Node.js 18+ | `brew install node` |
| Bun | `curl -fsSL https://bun.sh/install \| bash` |
| Xcode 15+ | Mac App Store |
| iPhone (iOS 17+) | Physical device, USB cable |
| Claude Code CLI | `npm install -g @anthropic-ai/claude-code` |


### Installation

#### Step 1: Clone and Setup

```bash
git clone https://github.com/edouard38000/visionclaude.git
cd visionclaude/ClaudeVision
./setup.sh
```

The interactive installer handles dependencies, API keys, and Xcode project generation:

<p align="center">
<img src="ClaudeVision/docs/images/setup-screenshot.png" alt="VisionClaude Setup" width="500" />
</p>

#### Step 2: Start the Channel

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

#### Step 3: Get Your Token

Open the dashboard in your browser:

```
http://localhost:18790
```

You'll see your **Channel Token**, your **Mac's IP address**, and copy buttons for both. The dashboard also lets you send messages to your phone, configure ElevenLabs TTS, and monitor activity.

#### Step 4: Connect Your Phone

Open the VisionClaude app on your iPhone, go to **Settings**, and enter:

| Setting | Value |
|---|---|
| **Address** | Your Mac's IP (shown on dashboard), or its Tailscale https address ([away from home](#use-it-away-from-home-tailscale)) |
| **Port** | `18790` |
| **Channel Token** | Copy from dashboard |

Tap **Connect**. You should see a green status indicator — you're now talking directly to your Claude Code session.

#### Step 5: Start Talking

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

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Usage

Point your camera at something and ask. The sections below cover what the app can do and every way to run it.

### Features

#### Vision
- **iPhone camera** — 1920x1080 (1080p) @ 30fps, continuous autofocus
- **Meta Ray-Ban glasses** — 1280x720 (720p) @ 30fps via DAT SDK
- High-performance `CADisplayLink` renderer (smooth video, not snapshots)
- 85% JPEG quality for accurate text/brand/object identification

#### Voice
- **STT**: Apple Speech Recognition in the phone's language (English if Apple can't both hear and speak it), on-device when iOS has that language's model
- **TTS**: ElevenLabs Eleven v4 Turbo (then Flash v2.5), streamed so the Reply voice starts while the rest is still arriving, or Apple TTS fallback
- Tap-to-interrupt: stop Claude mid-sentence
- The mic button turns listening on and off, and off lasts until you tap it again. **Disconnect** in Settings ends the session
- With Claude Code, if the computer goes away, the app tries again five times, then turns the mic and the camera off and says so
- Bluetooth mic routing for hands-free glasses operation
- Configurable from the web dashboard or iOS app settings

#### Channel Dashboard (http://localhost:18790)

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

#### Look: Claude sees only when it needs to
- Your words reach Claude without a picture. When a question needs sight, Claude calls the `look` tool, which asks the phone for a fresh Frame and returns it as an image (`detail: "high"` gives a larger Frame for reading small text).
- A Frame Claude already saw is never sent again: a second look with nothing new says so instead.
- Fallback: set `VISIONCLAUDE_FRAME_WITH_UTTERANCE=1` (environment or `~/.claude/channels/visionclaude/.env`) to send the newest Frame with every Utterance, still never twice.
- The look pattern comes from [evalstate/mcp-webcam](https://github.com/evalstate/mcp-webcam) (MIT).

#### Security
- **Shared secret token** — auto-generated, required for all connections
- Token stored at `~/.claude/channels/visionclaude/.channel-token` (owner-only permissions)
- Health endpoint is public; everything else requires auth
- The dashboard (`/`), `/token` and `/local-ip` answer only a browser on the computer itself, at `http://localhost:18790`. They refuse (403) any other peer, any Host other than `localhost`, `127.0.0.1` or `[::1]`, and any request carrying a proxy header (`X-Forwarded-For`, `Forwarded`, `Tailscale-User-Login`…). Tailscale Serve connects from 127.0.0.1 for a remote device, so its requests are refused too: the token never reaches the tailnet or the LAN. The phone never needs these routes; it uses the token you pasted into Settings.
- Override with `VISIONCLAUDE_TOKEN=your-custom-token` env var

#### Auto-Approve Permissions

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

### Gateway Mode (Alternative)

If you don't use Claude Code, the standalone gateway server works with just an Anthropic API key:

```bash
cd ClaudeVision/server
cp .env.example .env        # Add your ANTHROPIC_API_KEY
npm install && npm run build && npm start
```

Gateway Mode auto-discovers MCP servers from your Claude Desktop config and skills from your local repos. It uses the Claude API directly instead of going through Claude Code.

**Lock it with a key.** Without one, anyone on your network can use the gateway. Set `GATEWAY_API_KEY` in `ClaudeVision/server/.env` and restart the gateway: every request except `/health` must then send that key, as `Authorization: Bearer <key>` or in an `X-Gateway-Key` header. The iPhone app sends what you type in its Settings under **Gateway Key**, and the Android app what is in its **Channel Token** field.

#### Other Brains (Gateway Mode)

The gateway can answer with any OpenAI-compatible model instead of Claude, or with the Codex or Gemini CLI on your own subscription (below). Set `BRAIN` and `BRAIN_MODEL` in `ClaudeVision/server/.env`:

| `BRAIN` | Base URL used | You must set |
|---|---|---|
| `anthropic` (default) | Anthropic API | `ANTHROPIC_API_KEY`; `CLAUDE_MODEL` is optional |
| `openai` | `https://api.openai.com/v1` | `OPENAI_API_KEY`, `BRAIN_MODEL` (a model id from your OpenAI dashboard) |
| `gemini` | `https://generativelanguage.googleapis.com/v1beta/openai` | `GEMINI_API_KEY` (from Google AI Studio), `BRAIN_MODEL` (a Gemini model id) |
| `ollama` | `http://localhost:11434/v1` | `BRAIN_MODEL`: a model you pulled with `ollama pull`; no key |
| `lmstudio` | `http://localhost:1234/v1` | `BRAIN_MODEL`: the model id LM Studio shows; start its server first (`lms server start`); no key |
| `openai-compatible` | yours | `BRAIN_BASE_URL` (ending in `/v1`), `BRAIN_MODEL`, and `BRAIN_API_KEY` if the server needs one |

Optional for every OpenAI-compatible Brain:

- `BRAIN_BASE_URL` points a preset somewhere else (Ollama on another computer, for example).
- `BRAIN_API_KEY` replaces the preset's key variable.
- `BRAIN_VISION=false` for a text-only model: Frames are not sent, and the reply carries `frames_skipped`.
- `BRAIN_TOOLS=false` for a model without function calling: MCP tools are not offered.
- `BRAIN_TIMEOUT_MS` (default 120000) limits one call.

Every `/chat` reply says which Brain answered (`brain`). When the Brain can't be reached or refuses, `/chat` answers `502` with `fallback: true`, so the app can try another Brain instead of going silent.

##### Subscription CLI Brains: Codex and Gemini CLI

With a ChatGPT plan or a Google AI plan you can answer with it instead of an API key: the gateway runs the vendor's own command-line tool, signed in to your account. Each answer counts against **your plan's usage limits**, like using the CLI yourself.

| `BRAIN` | Runs | Your plan | Set up |
|---|---|---|---|
| `codex` | `codex exec --json` (Codex CLI) | ChatGPT (Plus, Pro, Business...) | `./scripts/setup-cli-brain.sh codex` (Mac) or `.\scripts\setup-cli-brain.ps1 codex` (Windows), from `ClaudeVision/server` |
| `gemini-cli` | `gemini --output-format stream-json` (Gemini CLI) | Google AI plan with Gemini CLI | `./scripts/setup-cli-brain.sh gemini` or `.\scripts\setup-cli-brain.ps1 gemini` |

The setup script installs the CLI (npm, or Homebrew on a Mac without npm) and opens its sign-in; you finish the sign-in in your browser. Then set `BRAIN=codex` or `BRAIN=gemini-cli`, or add them to `BRAIN_CHOICES`.

- One CLI run per Utterance. The next Utterance of the same conversation resumes the CLI's own session (`codex exec resume <id>`, `gemini --resume <id>`), so the CLI keeps the history.
- Frames are written to temporary JPEG files, passed to the CLI (`-i` for Codex, an `@file` reference for Gemini) and deleted after the run.
- The gateway's MCP servers are registered for each run (`-c mcp_servers...` for Codex; `.gemini/settings.json` in the run folder for Gemini, marked `trust` since nobody can approve a tool headless), so the CLI can use the same tools. `BRAIN_TOOLS=false` leaves them out.
- `BRAIN_MODEL` (or `CODEX_MODEL`, `GEMINI_CLI_MODEL` for a choice) picks the CLI's model; empty uses the CLI's default. `BRAIN_COMMAND` points at the executable if it isn't on `PATH`. `BRAIN_TIMEOUT_MS` (default 180000) limits one run.
- When the CLI is missing, signed out or out of plan limits, `/chat` answers `502` with `fallback: true`, and the error says how to sign in.
- Google says Gemini CLI was replaced by Antigravity CLI for unpaid-tier and Google One users on 18 June 2026: check your plan still includes Gemini CLI.

##### Several Brains, picked in the app

`BRAIN` answers first. `BRAIN_CHOICES` adds others the app may switch to, for example `BRAIN_CHOICES=ollama,gemini`. A Brain other than `BRAIN` reads its settings under its own name instead of `BRAIN_`: `OLLAMA_MODEL`, `OLLAMA_BASE_URL`, `GEMINI_API_KEY`, `GEMINI_MODEL`, `LMSTUDIO_VISION=false`, `OPENAI_COMPATIBLE_BASE_URL`, and so on. A choice whose settings are missing is left out with a warning; startup goes on.

`GET /config` lists them (`brains`: name, vision, tools, and `local` when it runs on the computer) and names the one answering (`brain`). `POST /config {"brain": "ollama"}` switches it, with that Brain's own model.

In the app, Settings → Brain picks one: Claude Code (the channel, the default) or a Brain the gateway offers. Below it is the fallback order (by default: the picked Brain, then each model running on the computer, then phone-only). When the picked Brain can't be reached, the next one answers and the conversation says so; the main screen's top bar always shows the Brain answering and a green (online) or orange (offline) dot. If the gateway is locked with a key (`GATEWAY_API_KEY`), type that key in the iPhone app's Settings, under **Gateway Key**. Phone-only means the iPhone answers by itself, with no computer: simple questions about the Frame, in 1 to 3 spoken sentences. It runs Apple's on-device model when Apple Intelligence is on and ready, and otherwise Qwen2-VL 2B (4-bit) with MLX, a 1.26 GB download you start once, while online, in Settings → Phone-only Brain (it shows the size and asks first; a question never starts the download). It needs iOS 27 or later; on older iOS, or before the download, the app says no Brain can be reached. Phone-only can also be picked as the Brain in Settings. Claude Code and the gateway share one address, so the app falls back between gateway Brains only.

##### Local model on the computer (Ollama)

A model on your Mac or PC answers with no internet and sends nothing out. The setup scripts offer it as Step 3b, or on its own:

```bash
./setup.sh --ollama-only                 # Mac
```

```powershell
.\setup.ps1 -OllamaOnly                  # Windows
```

The step installs Ollama if it's missing (`curl -fsSL https://ollama.com/install.sh | sh` on a Mac, `irm https://ollama.com/install.ps1 | iex` on Windows, both from ollama.com/download), picks a vision model for the machine, runs `ollama pull` for it, adds `ollama` to `BRAIN_CHOICES` and sets `OLLAMA_MODEL` in `ClaudeVision/server/.env`. When no Claude key is set it also sets `BRAIN=ollama`, so the gateway can start. Then it checks the model: Ollama answers, the model is pulled, it has vision, and it describes a test picture through the same Brain the gateway uses. Run the check again any time:

```bash
cd ClaudeVision && bun server/src/ollama-setup.ts check --model gemma4:e4b
```

**Download the model once while online.** After that it works offline. The model the setup picks:

| Machine | Measured by | Model | Download |
|---|---|---|---|
| Mac with Apple Silicon, under 16 GB | unified memory | `gemma4:e2b` | ~7.5 GB |
| Mac with Apple Silicon, 16–31 GB | unified memory | `gemma4:e4b` | ~9.5 GB |
| Mac with Apple Silicon, 32 GB or more | unified memory | `gemma4:26b` | ~16 GB |
| PC with a graphics card of 6–9 GB | graphics memory | `gemma4:e2b` | ~4.6 GB |
| PC with a graphics card of 10–19 GB | graphics memory | `gemma4:e4b` | ~6.6 GB |
| PC with a graphics card of 20 GB or more | graphics memory | `gemma4:26b` | ~19 GB |
| No usable GPU (Intel Mac, PC without a 6 GB card) | RAM | `gemma4:e2b` under 16 GB, else `gemma4:e4b` | ~4.6–6.6 GB |

The size is what `ollama pull` downloads, and the disk space the model then takes. On a Mac with Apple Silicon, Ollama pulls the model's MLX build, which is bigger (`gemma4:e4b` takes 9.5 GB there); every other computer gets the GGUF build that ollama.com lists first. Sizes checked on 10 Dec 2026 against Ollama's registry; Ollama can change a tag's build, so `ollama list` shows the real size after the pull.

The models are a placeholder: the test script (#12) sets the default once it has run on a real Mac and Windows PC. Graphics memory comes from `nvidia-smi`, or on Windows from the AMD/Intel driver. You can answer "n" at the suggestion and type any Ollama model with vision.

To see what the step would do without installing, downloading or writing anything: `./setup.sh --ollama-only --dry-run` (`.\setup.ps1 -OllamaOnly -DryRun`). Add `--ram-gb 8` / `--vram-gb 12` (`-RamGb`, `-VramGb`) to try other machines, and `--yes` (`-Yes`) to accept every default.

**LM Studio instead.** If you prefer LM Studio, download a vision model in it, start its server (`lms server start`), and set `BRAIN_CHOICES=lmstudio` and `LMSTUDIO_MODEL=<the model id LM Studio shows>` in `server/.env` by hand; the setup scripts only install Ollama.

#### Adding MCP Servers (Gateway Mode)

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

### Offline

The glasses keep answering with no internet: a [local model on the computer](#local-model-on-the-computer-ollama) answers, the phone turns your words into text on its own chip, and the Reply voice is the phone's own voice. The phone reaches the computer over a Wi-Fi that has no internet, or with the computer joined to the phone's hotspot, by its IP address.

Claude Code and the cloud Brains (OpenAI, Gemini, the Codex and Gemini CLIs) need the internet, so offline answers come from the gateway with Ollama (or LM Studio). [Tailscale](#use-it-away-from-home-tailscale) doesn't help here either: it needs its own servers to connect.

**What the app does by itself.** It checks for internet when the network changes and every 30 seconds (it opens Apple's connectivity page, `https://www.apple.com/library/test/success.html`). With no internet:

- speech-to-text is required to run on the phone (`requiresOnDeviceRecognition`), so nothing waits on Apple's servers;
- the Reply voice is the phone's own voice at once, instead of waiting for ElevenLabs. Online, it stays the ElevenLabs voice, with the phone's voice as before when ElevenLabs can't be reached.

When the internet comes back, both switch back on their own.

#### Before you go offline (while still online)

Do these once, with internet:

1. **Pull the local model.** Run the Ollama step on the computer (`./setup.sh --ollama-only` on a Mac, `.\setup.ps1 -OllamaOnly` on Windows; see [Local model on the computer](#local-model-on-the-computer-ollama)). It downloads the model and adds `ollama` to `BRAIN_CHOICES`.
2. **Turn on on-device speech on the iPhone.** Settings → General → Keyboard → **Enable Dictation** on, with the language the app listens in among your keyboards: the iPhone's own, region included (such as French (Belgium)), or English (US) if Apple can't both hear and speak that one. iOS then downloads the speech model for that language. On-device recognition needs an iPhone XS or newer; without it the app can't hear you offline and says *Speech recognition unavailable*.
3. **Install the app and pair the glasses.** Pair while online: whether Meta glasses need Meta's servers to connect is not checked yet (at first pairing, for example), so pair them with internet once.
4. **Check the Brain.** Start the gateway (below) and pick **ollama** in the app's Settings → Brain, or keep your usual Brain and leave Ollama in the fallback order: when the usual Brain can't be reached, Ollama answers.

#### Step by step: Mac

1. Start Ollama (the menu bar app, or `ollama serve` in a terminal).
2. Start the gateway:

   ```bash
   cd ClaudeVision/server
   npm install        # first time only
   npm run build      # first time, and after each git pull
   npm start
   ```

   `npm start` runs the built gateway (`dist/`), which a fresh clone doesn't have yet; `ClaudeVision/start.sh`, if the full setup wrote it, installs and builds first when `node_modules` or `dist` is missing (it doesn't rebuild after a pull). The gateway listens on port `18790` on every network.
3. Join the network the phone uses:
   - **A Wi-Fi with no internet** (a travel router, or your home Wi-Fi with its internet down): join it on the Mac and on the iPhone.
   - **The phone's hotspot:** on the iPhone, Settings → Personal Hotspot → **Allow Others to Join** (and **Maximize Compatibility** if the Mac doesn't see it). On the Mac, pick the iPhone in the Wi-Fi menu.
4. Find the Mac's IP: `ipconfig getifaddr en0` (on the phone's hotspot it is usually `172.20.10.2`). `.local` names are unreliable on a hotspot, so use the IP.
5. In the iOS app → Settings, set **Address** to that IP and **Port** to `18790`, then **Connect**.
6. If macOS asks whether `node` may accept incoming connections, allow it. If the iPhone asks whether VisionClaude may find devices on your local network, allow it.

#### Step by step: Windows

1. Start Ollama (it runs in the system tray after install; or `ollama serve` in PowerShell).
2. Start the gateway:

   ```powershell
   cd ClaudeVision\server
   npm install        # first time only
   npm run build      # first time, and after each git pull
   npm start
   ```

   `npm start` runs the built gateway (`dist\`), which a fresh clone doesn't have yet; the `start.ps1` that `setup.ps1` wrote installs and builds first when `node_modules` or `dist` is missing (it doesn't rebuild after a pull). The gateway listens on port `18790`.
3. Join the network the phone uses:
   - **A Wi-Fi with no internet:** join it on the PC and on the iPhone.
   - **The phone's hotspot:** on the iPhone, Settings → Personal Hotspot → **Allow Others to Join**, and turn on **Maximize Compatibility** (many PCs only see the 2.4 GHz hotspot). On the PC, pick the iPhone from the Wi-Fi list.
4. **Mark that network Private.** Windows often makes a Wi-Fi with no internet *Public*, and the firewall then blocks the phone. Settings → Network & internet → Wi-Fi → (the network) → **Private network**.
5. Find the PC's IP: `ipconfig`, the **IPv4 Address** under *Wireless LAN adapter Wi-Fi* (on the phone's hotspot it is usually `172.20.10.2`). Windows doesn't answer `.local` names, so use the IP.
6. In the iOS app → Settings, set **Address** to that IP and **Port** to `18790`, then **Connect**.
7. If Windows Firewall asks whether Node.js may use the network, allow it on private networks.

#### Notes on the hotspot

- iOS turns Personal Hotspot off in airplane mode, and it needs **Mobile Data** switched on to start. For a test with no internet at all, a Wi-Fi with no internet is simpler; on the hotspot, the phone is offline only where it has no signal.
- The phone's hotspot gives the computer an address in `172.20.10.0/28`. It can change when the computer rejoins: check it again with step 4 if the app stops connecting.
- With the hotspot on and a signal, the computer may use the phone's mobile data. The glasses don't need it: the phone, the computer and Ollama talk over the hotspot only.

### Supported glasses

VisionClaude talks to every camera through one glasses interface (camera, mic, speaker), with one adapter per brand. Pick yours in Settings → **Glasses**; the app remembers the choice. Glasses with no speaker play Claude's voice on the phone.

| Glasses | Status | Camera | Mic | Speaker | How |
|---|---|---|---|---|---|
| **iPhone camera** | Supported | Live video | Phone (or any Bluetooth headset) | Phone | AVFoundation |
| **Meta** (Ray-Ban Meta, Oakley Meta, Meta Ray-Ban Display) | Supported | Live video | Glasses, as a Bluetooth headset | Glasses, as a Bluetooth headset | [Meta Wearables DAT](https://github.com/facebook/meta-wearables-dat-ios) (setup below) |
| **Mentra Live** | Supported, not yet tested on the glasses | One photo per Look (1280x960), plus a slow preview photo | Glasses (PCM over Bluetooth LE) | Glasses, as a Bluetooth headset: pair them in iOS Settings › Bluetooth first | [MentraBluetoothSDK](https://github.com/Mentra-Community/mentra-bluetooth-sdk-ios) (Apache-2.0) |
| **Brilliant Labs Halo** | Supported (not yet tried on the glasses) | One photo per Look (640x480) | Glasses (16 kHz PCM over Bluetooth LE) | Glasses (bone conduction, PCM over Bluetooth LE) | Native CoreBluetooth port of [Halo's documented BLE protocol](https://docs.brilliant.xyz/halo/halo-sdk-bluetooth-specs/) and Lua API ([brilliant_sdk](https://github.com/brilliantlabsAR/brilliant_sdk), BSD-3). Turn Halo on and pick it in Settings; iOS asks to pair on first connect |
| Simulated glasses | Debug builds only | Fixture photo | Fixture recording | Phone | For tests and trying the app without hardware |

**Left out, and why.** These sell well but can't give their camera to an iPhone app today:

| Glasses | Why not |
|---|---|
| Rokid Glasses | The iOS SDK (`RGCxrClient`, CXR-L) gives the mic but not the camera; the richer CXR-M SDK is Android-only and business-gated. Camera frames would need our own Android app on the glasses. |
| Xiaomi AI Glasses | No public SDK; sold in mainland China only. |
| Alibaba Quark / Qwen glasses | No public SDK; sold in mainland China only. |
| RayNeo V3 / X3 Pro, XREAL One + Eye | SDKs are Android and Unity only. |
| Snap Spectacles | The camera is reachable only inside a Lens; the phone kit is Bluetooth messaging. |
| Solos AirGo Vision | SDK behind a paid ($1,999) programme with no public docs. |
| Brilliant Labs Frame | Same protocol as Halo but no speaker; can reuse the Halo adapter later. |
| Even Realities G1/G2, Vuzix Z100, Halliday | No camera. |

Sources and full tables: [docs/research/glasses-market.md](docs/research/glasses-market.md) (which glasses sell, worldwide and US) and [docs/research/glasses-sdk.md](docs/research/glasses-sdk.md) (which an iPhone app can drive). Adding a brand means writing one adapter under `ClaudeVision/ios/ClaudeVision/Glasses/Adapters/` and listing it in `GlassesRegistry.swift`.

#### Meta glasses setup

1. Install **Meta AI** app → pair glasses via Bluetooth
2. **Verify your identity** (required by Meta since 9 Dec 2026, before Developer Mode works). Sign in to the [Wearables Developer Center](https://wearables.developer.meta.com/) with a Managed Meta Account (work.meta.com). Go to **Team → Verification → Verify my identity**. Persona runs the check: a photo ID and a selfie. It usually takes a few minutes. See Meta's [identity verification guide](https://wearables.developer.meta.com/docs/develop/verification/identity/).
3. **Connect your Meta account**: in the Developer Center, go to **Team → Members**. On your own row, under **Meta account**, click **Connect**. Enter the email of the Meta account signed in to the Meta AI app (the one paired with your glasses), then click **Get link**. Open the link while logged in to that account and accept. Your row then shows **Connected**. See Meta's [onboarding guide](https://wearables.developer.meta.com/docs/develop/dat/onboarding-and-organization-management/).
4. **Developer Mode**: Meta AI → Settings → your glasses → Developer Mode → ON
5. Restart glasses (hold button 15s to power off, press to power on)
6. Register at [developers.meta.com](https://developers.meta.com): Create app → Wearables → iOS config (Team ID + Bundle ID `com.claudevision.app`) → create version → assign to release channel
7. In VisionClaude: Settings → **Glasses**, pick **Meta (Ray-Ban / Oakley)**
8. In the same section: **Connect Glasses via Meta AI** → Approve

If the app says the glasses need an update, it means the glasses' own software, not the Meta AI app: Meta AI → Devices → your glasses → Settings → software update.

The DAT SDK is included via SPM from [facebook/meta-wearables-dat-ios](https://github.com/facebook/meta-wearables-dat-ios).

By using the Wearables Device Access Toolkit, you agree to the [Meta Wearables Developer Terms](https://wearables.developer.meta.com/terms) and [Acceptable Use Policy](https://wearables.developer.meta.com/acceptable-use-policy).

### Android

The Android app (`ClaudeVision/android/`, Kotlin and Jetpack Compose, Android 10 or later) speaks the same channel protocol as the iPhone app, so the same channel and gateway serve both.

- **Address, Port, Channel Token**: the same three settings as on iOS. A full `https://…ts.net` Address works too ([Tailscale](#use-it-away-from-home-tailscale): install Tailscale on the Android phone as well).
- **Connection**: the screen stays on while the app is connected. With Claude Code, if the computer goes away, the app tries again five times, then says so and shows **Connect**. With a gateway Brain, you notice at your next question.
- **Look**: Claude asks for a Frame only when it needs to see. Frames are downscaled the same way (1024 px long edge, 1920 px for a high-detail Look, JPEG quality 0.85).
- **Voice**: on-device speech recognition (Android 12+ uses the on-device recognizer, older phones prefer offline), and the streamed Reply voice. The phone's own text-to-speech takes over when the stream doesn't start within 10 seconds or the phone is offline.
- **Brains**: Claude Code (the channel) or any gateway Brain from `/config`, with the same fallback order as iOS. Phone-only (an on-device model) is not on Android yet.
- **Glasses**: the phone camera and mic, or Meta Ray-Ban/Oakley glasses through Meta's [Wearables Device Access Toolkit for Android](https://github.com/facebook/meta-wearables-dat-android) (from Maven Central). The glasses' mic and speaker work as a Bluetooth headset.

#### Build and install

You need Android Studio (or JDK 17+ and the Android SDK).

```bash
cd ClaudeVision/android
./gradlew :app:installDebug
```

`./gradlew :app:testDebugUnitTest` runs the unit tests (CI runs them with `:app:assembleDebug` on every pull request).

#### Meta glasses on Android

1. In the Meta AI app, pair the glasses and turn on **Developer Mode** (as in [Meta glasses setup](#meta-glasses-setup)). In Developer Mode the app needs no Meta credentials.
2. For a release build, register the app at [developers.meta.com](https://developers.meta.com) (Android config, package `com.claudevision.android`) and put its IDs in `ClaudeVision/android/local.properties`, which git ignores:
   ```properties
   mwdat_application_id=...
   mwdat_client_token=...
   ```
3. In the app: Settings → **Glasses** → **Meta Ray-Ban**, then **Connect in Meta AI** and approve. The first Look asks for the glasses camera permission in Meta AI.

---

### ElevenLabs Voices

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

### Architecture

```
ClaudeVision/
├── channel/                    # Channel Mode (recommended)
│   ├── server.ts               # MCP channel + WebSocket + dashboard
│   ├── status.html             # Retro web dashboard
│   └── package.json
├── server/                     # Gateway Mode (standalone alternative)
│   ├── src/
│   │   ├── index.ts            # Express + branded ASCII console
│   │   ├── claude-client.ts    # Claude API + vision + tool loop
│   │   ├── mcp-manager.ts      # MCP server lifecycle (stdio + remote)
│   │   ├── skill-loader.ts     # SKILL.md auto-discovery
│   │   └── routes/             # REST endpoints
│   └── skills/                 # Built-in skills
├── ios/                        # iOS app (Swift/SwiftUI)
│   ├── Models/                 # Config, API types
│   ├── Glasses/                # Glasses interface + one adapter per brand
│   ├── Services/               # Speech, Frame prep, bridge
│   ├── ViewModels/             # Session orchestrator
│   └── Views/                  # UI (Apple HIG design)
├── android/                    # Android app (Kotlin/Jetpack Compose)
├── setup.sh                    # Interactive installer (setup.ps1 on Windows)
├── LICENSE                     # MIT
├── CONTRIBUTING.md
└── CODE_OF_CONDUCT.md
```

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Roadmap

- [ ] Meta glasses: keep streaming in the background and with the phone locked ([#65](https://github.com/edouard38000/visionclaude/pull/65))
- [ ] Test script that sets the default local models ([#12](https://github.com/edouard38000/visionclaude/issues/12))
- [ ] Phone-only Brain on Android
- [ ] Try the Mentra Live and Brilliant Labs Halo adapters on the real glasses

See the [open issues](https://github.com/edouard38000/visionclaude/issues) for the full list.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md), then:

1. Fork the repository
2. Create a branch (`git checkout -b feature/your-feature-name`)
3. Commit your changes
4. Push the branch and open a pull request

A fix that also applies to the original project is worth sending to [mrdulasolutions/visionclaude](https://github.com/mrdulasolutions/visionclaude) as well.

### Top contributors

<a href="https://github.com/edouard38000/visionclaude/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=edouard38000/visionclaude" alt="Contributors" />
</a>

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## License

MIT, see [LICENSE](LICENSE). Copyright (c) 2026 MR Dula Solutions, the original author; the fork's changes are under the same license.

## Contact

Fork: [@edouard38000](https://github.com/edouard38000), [github.com/edouard38000/visionclaude](https://github.com/edouard38000/visionclaude)

Original project: [@mrdulasolutions](https://github.com/mrdulasolutions), [github.com/mrdulasolutions/visionclaude](https://github.com/mrdulasolutions/visionclaude)

## Acknowledgments

- [@mrdulasolutions](https://github.com/mrdulasolutions) for creating VisionClaude
- [Quentin1312](https://github.com/Quentin1312/visionclaude) and [giovan-o](https://github.com/giovan-o/visionclaude), whose forks the Windows fixes come from
- [evalstate/mcp-webcam](https://github.com/evalstate/mcp-webcam) (MIT) for the look pattern
- [Meta Wearables DAT](https://github.com/facebook/meta-wearables-dat-ios), [MentraBluetoothSDK](https://github.com/Mentra-Community/mentra-bluetooth-sdk-ios) (Apache-2.0) and Brilliant Labs' [brilliant_sdk](https://github.com/brilliantlabsAR/brilliant_sdk) (BSD-3)
- [Best-README-Template](https://github.com/othneildrew/Best-README-Template) for this README's structure


## Disclaimer

This project is not affiliated with, endorsed by, or officially connected to Anthropic, PBC, Meta Platforms, Inc., or ElevenLabs, Inc. Claude is a trademark of Anthropic. Meta, Ray-Ban, and the Meta Wearables Device Access Toolkit are trademarks of Meta Platforms, Inc. ElevenLabs is a trademark of ElevenLabs, Inc.

<p align="right">(<a href="#readme-top">back to top</a>)</p>
