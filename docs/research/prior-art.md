# Prior art: six needs for the VisionClaude fork

Researched 2026-12-08 for edouard38000/visionclaude (fork of mrdulasolutions/visionclaude).
Rule followed: reuse before building. Stars and last-push dates come from the GitHub API on
the research date. No paid API calls were made.

What the code does today (read before searching, so candidates fit):

- `ClaudeVision/ios/ClaudeVision/Services/CameraManager.swift` turns each phone-camera
  `CVPixelBuffer` into a full-size `UIImage` (a new `CIContext()` per frame) and calls
  `jpegData(compressionQuality: 0.5)`. There is no downscale.
  `RayBanManager.swift` does the same for glasses frames, which DAT streams at 720x1280, 30 fps.
- `ClaudeVision/channel/server.ts` (Bun) is a Claude Code channel: `Bun.serve` on `0.0.0.0:18790`
  with `/ws`, `/upload`, `/files/` and a bearer token. Images are saved to
  `~/.claude/channels/visionclaude/inbox` and pushed as a channel notification with a
  `file_path` meta attribute, which Claude then `Read`s. Its tools are `reply` and
  `edit_message`. TTS is a blocking `POST /v1/text-to-speech/{voice}` (`eleven_flash_v2_5`):
  the whole MP3 is written to `outbox/`, and its `/files/` URL goes to the phone, which
  downloads it and plays it with `AVAudioPlayer(data:)`.
- `Info.plist` sets only `NSAllowsLocalNetworking`. The default host is `<mac>.local`, over
  plain `http://` and `ws://`.
- The iOS deployment target is 17.0, and speech recognition is `SFSpeechRecognizer`.
  The server also uses mac-only `open` and `osascript` calls.

---

## 1. Downscale and JPEG re-encode on iOS before upload

### What Claude actually charges (this corrects the brief's `w*h/750`)

Anthropic's vision docs (fetched 2026-12-08) no longer use `w*h/750`. An image now costs
**`⌈w/28⌉ × ⌈h/28⌉` visual tokens** (28x28 patches). Each model tier caps it:

| Tier | Models | Max long edge | Max visual tokens |
|---|---|---|---|
| High-resolution | Claude 4.7 and later (Opus 5.5 included) | 2,576 px | 4,784 |
| Standard | all others | 1,568 px | 1,568 |

Larger images are downscaled server-side, keeping their aspect ratio. Other limits: 8000x8000 px
max, and a stricter per-image limit once a request holds more than 20 images (the docs say to
stay under 3,000 px per side). Formats are JPEG,
PNG, GIF and WebP (no HEIC). The docs warn that "heavy JPEG compression can make text
difficult to read".
Source: https://platform.claude.com/docs/en/build-with-claude/vision

What our frames cost:

| Frame | Tokens |
|---|---|
| Phone 1080x1920 (today, unscaled) | 2,691 (Opus 5.5) |
| Glasses 720x1280 (DAT `.high`) | 1,196 |
| 576x1024 | 777 |
| 432x768 | 448 |

Claude Code also scales MCP and inline images down to fit the model's limits, and keeps the
original in `tool-results/` (https://code.claude.com/docs/en/mcp, "Images in tool results").

How other glasses apps size frames: VisionClaw (Intent-Lab/VisionClaw, 2.7k stars) and the
Meta DAT CameraAccess sample send `jpegData(compressionQuality: 0.8)` at native size, with no
downscale. None of the visionclaude forks change frame size either. No prior art beats doing it
ourselves with the platform's built-ins.

| Candidate | Link | Stars / last push | Licence | Fit | Gaps |
|---|---|---|---|---|---|
| **Core Image** (built-in): `CIImage(cvPixelBuffer:)` → `CILanczosScaleTransform` or `.transformed(by:)` → one shared `CIContext.jpegRepresentation(of:colorSpace:options:)` with `kCGImageDestinationLossyCompressionQuality` | developer.apple.com/documentation/coreimage | Apple SDK | n/a | Phone frames already arrive as `CVPixelBuffer` and already go through CIImage. GPU-backed, one call from buffer to JPEG. Also fixes the per-frame `CIContext()` (Apple says to reuse contexts). | None for our use |
| **ImageIO** (built-in): `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceThumbnailMaxPixelSize`, `CGImageDestination` for JPEG; or `UIImage.preparingThumbnail(of:)` (iOS 15+) | developer.apple.com/documentation/imageio; WWDC18 session 219 "Image and Graphics Best Practices" | Apple SDK | n/a | Best for glasses frames, which arrive as `UIImage`. Memory-cheap downsampling. | Needs encoded data or a CGImage first |
| **vImage / Accelerate** (built-in): `vImageScale_ARGB8888` | developer.apple.com/documentation/accelerate/vimage | Apple SDK | n/a | Fastest CPU path | Verbose (buffer management); not needed at 1 fps |
| Kingfisher `DownsamplingImageProcessor` | github.com/onevcat/Kingfisher | 24.4k / 2026-12-08 | MIT | Wraps ImageIO downsampling | Built for loading remote images; a large dependency for one call |
| SDWebImage | github.com/SDWebImage/SDWebImage | 25.6k / 2026-04-15 | MIT | Same idea | Same gap; Objective-C core |

**Pick: built-ins.** Use Core Image for `CVPixelBuffer` frames and `UIImage.preparingThumbnail(of:)`
or ImageIO for glasses `UIImage`s, then JPEG at quality 0.7.

- Default long edge: 1280 (the glasses' native size, about 1.2k tokens).
- "Glance" mode: 768 (about 450 tokens).
- "Read text" mode: up to 1568, which stays under the standard-tier cap.

Keep one shared `CIContext`. No library: three Apple APIs already do this in about 20 lines.

---

## 2. A "look" pull tool: MCP tool that returns the latest camera frame

How it works: per the MCP spec (2025-11-25), a tool result can hold
`{ "type": "image", "data": "<base64>", "mimeType": "image/jpeg" }`
(https://modelcontextprotocol.io/specification/2025-11-25/server/tools). Claude Code shows PNG,
JPEG, GIF and WebP tool-result images inline to the model and saves the original under
`tool-results/` (v2.1.283+). Image results count toward `MAX_MCP_OUTPUT_TOKENS` (default
25,000), so a downscaled 1280 JPEG fits easily (https://code.claude.com/docs/en/mcp).

Channel tools are ordinary MCP tools on the same server, so `look` sits next to `reply` in
`ListToolsRequestSchema` (https://code.claude.com/docs/en/channels-reference). Channel
*notifications*, by contrast, carry only a string `content` plus string `meta`. That is why
push-mode images go through a `file_path` attribute, as Anthropic's own fakechat channel does.

| Candidate | Link | Stars / last push | Licence | Fit | Gaps |
|---|---|---|---|---|---|
| **evalstate/mcp-webcam** (TS): `capture` and `screenshot` tools return the current webcam image as MCP image content; also exposes it as a Resource | github.com/evalstate/mcp-webcam | 126 / 2026-12-01 | MIT | Closest match: "latest frame" pulled through a tool, in TypeScript. Copy its image-result shape. | Browser webcam UI and its own HTTP server; not a channel; we only need the pattern |
| **anthropics/claude-plugins-official `external_plugins/fakechat`** (Bun channel) | github.com/anthropics/claude-plugins-official/tree/main/external_plugins/fakechat | 49.4k / 2026-12-08 | Apache-2.0 | Our server is already shaped like it (same `file_path` meta, same instructions wording). The reference for channel and tool conventions. | No pull/look tool |
| **modelcontextprotocol/servers `src/everything`** | github.com/modelcontextprotocol/servers | 92.7k / 2026-12-08 | MIT/Apache (NOASSERTION in API) | Reference implementation of an image tool result with the TS SDK | Demo only |
| openclaw/Peekaboo (Swift + MCP, macOS screen capture for agents) | github.com/openclaw/Peekaboo | 5.6k / 2026-12-08 | MIT | Mature "see" tool, image-in-tool-result | macOS screen, not a phone camera; Swift, not our Bun server |

**Pick: add a `look` tool to `channel/server.ts` following mcp-webcam's result shape.** It is
about 20 lines: read the newest JPEG in `inbox/` (or ask the phone over `/ws` for a fresh frame,
with a timeout), then return `[{type:'image', data, mimeType:'image/jpeg'}, {type:'text', text:'<source, age>'}]`.
There is no dependency to adopt. The existing `@modelcontextprotocol/sdk` already types image
content.

---

## 3. ElevenLabs streaming TTS: Bun server → iOS

Facts:

- **HTTP streaming** is `POST /v1/text-to-speech/{voice_id}/stream`. Output formats:
  `mp3_22050_32` … `mp3_44100_192`, `pcm_8000` … `pcm_48000`, `ulaw_8000`, opus.
  `optimize_streaming_latency` is deprecated.
  (https://elevenlabs.io/docs/api-reference/text-to-speech/stream)
- **WebSocket input streaming** is `wss://api.elevenlabs.io/v1/text-to-speech/{voice_id}/stream-input`:
  an init message with `" "`, text chunks, `flush`, then close; replies are base64 audio
  chunks. ElevenLabs says to use it "where you need to stream audio data as it becomes
  available" and to use HTTP when "input text is available up-front".
  **It does not support `eleven_v3` or `eleven_v4`**
  (https://elevenlabs.io/docs/developers/websockets,
  https://elevenlabs.io/docs/api-reference/text-to-speech/v-1-text-to-speech-voice-id-stream-input).
- Models (https://elevenlabs.io/docs/models):

  | Model | Median latency | WebSocket |
  |---|---|---|
  | `eleven_v4_turbo` | about 100 ms | yes, via the Text to Dialogue WebSocket |
  | `eleven_v3_conversational` | about 165 ms | Text to Dialogue WebSocket |
  | `eleven_v4` | not stated (high quality) | no |

- Our `reply` tool always gets Claude's **whole text at once**. So HTTP streaming fits, and
  input-streaming WebSockets add nothing.
- The JS SDK call is `elevenlabs.textToSpeech.stream(voiceId, { modelId, text, outputFormat })`
  in `@elevenlabs/elevenlabs-js`.

| Candidate | Link | Stars / last push | Licence | Fit | Gaps |
|---|---|---|---|---|---|
| **Plain `fetch` to `/stream`** (what server.ts already does, minus buffering) | elevenlabs.io/docs/api-reference/text-to-speech/stream | n/a | n/a | Bun can return `new Response(elevenResp.body)` and pipe the bytes straight to the phone as they arrive. No dependency. | Error handling and retries are ours |
| **@elevenlabs/elevenlabs-js** | github.com/elevenlabs/elevenlabs-js | 457 / 2026-12-08 | MIT | Typed `textToSpeech.stream` that returns an async iterable | One more dependency for one endpoint |
| **dimitris-c/AudioStreaming** (iOS player) | github.com/dimitris-c/AudioStreaming | 381 / 2026-12-07 | MIT | AVAudioEngine-based progressive playback of MP3/AAC from a URL, iOS 15+. Also takes a custom `CoreAudioStreamSource` (see `CustomStreamSource.swift` in its demo), so chunks from our WebSocket could feed it. | Must check behaviour with the glasses' Bluetooth HFP route |
| **AVAudioEngine + `AVAudioPlayerNode.scheduleBuffer`** (built-in) with `pcm_24000` | developer.apple.com/documentation/avfaudio/avaudioplayernode | Apple SDK | n/a | Lowest latency, no MP3 decode; PCM frames over the existing `/ws` | We write the buffer queue (about 60 lines); PCM is about 6x the bytes of MP3 |
| elevenlabs/elevenlabs-swift-sdk | github.com/elevenlabs/elevenlabs-swift-sdk | 122 / 2026-11-18 | MIT | n/a | It is the Conversational AI (agents, LiveKit) SDK, not a TTS stream player. Wrong tool. |
| tanhakabir/SwiftAudioPlayer | github.com/tanhakabir/SwiftAudioPlayer | 619 / 2022-12-10 | MIT | Streaming AVAudioEngine player | Unmaintained since 2022 |

**Pick:**

- **Server:** a plain `fetch` to `/v1/text-to-speech/{voice}/stream` (no SDK). Use
  `model_id: eleven_v4_turbo` (about 100 ms), fall back to `eleven_flash_v2_5`, and use
  `output_format: mp3_44100_64`.
- **Flow:** the server sends `reply` with a `/tts/<id>` URL at once, and that route pipes the
  ElevenLabs body through as it arrives.
- **Phone:** play the URL with **AudioStreaming** (MIT), so playback starts on the first chunk
  instead of after the full download.
- **Before shipping:** confirm the account's models with the free `GET /v1/models`
  (`can_do_text_to_speech`). Keep `eleven_v4` for when quality matters more than latency.

---

## 4. Remote access: phone → Mac away from home Wi-Fi

Facts:

- `tailscale serve --bg --https=443 localhost:18790` puts the server at
  `https://<mac>.<tailnet>.ts.net`, with a real TLS cert. It needs HTTPS certificates enabled
  in the tailnet. It stays up across reboots, and `tailscale serve reset` undoes it.
  Serve is tailnet-only and adds `Tailscale-User-Login` identity headers.
  (https://tailscale.com/kb/1312/serve, https://tailscale.com/docs/reference/tailscale-cli/serve)
- Funnel exposes the same thing to the public internet. A port is either Serve or Funnel, not
  both.
- The Tailscale docs don't mention WebSockets. In practice they work through Serve as
  `wss://<host>.<tailnet>.ts.net`: OpenClaw documents exactly that, and forum and DEV reports
  agree.
- **ATS:** two forks hit this in real use, and both "fixed" it with `NSAllowsArbitraryLoads`:
  jkm169/visionclaude (commit "Allow http voice-clip downloads over Tailscale") and
  Richard1611/visionclaude.
  - `NSAllowsLocalNetworking` does **not** cover plain `http://100.x.y.z` Tailscale addresses.
    iOS blocked the TTS download, and replies fell back to the robotic voice.
  - With Serve's `https://…ts.net` and `wss://`, ATS passes **with no exception at all**, and
    the token stops travelling in clear text.

| Candidate | Link | Stars / last push | Licence | Fit | Gaps |
|---|---|---|---|---|---|
| **Tailscale Serve** | github.com/tailscale/tailscale | 40.6k / 2026-12-08 | BSD-3-Clause (client) | HTTPS and WSS on a valid cert, private to the tailnet, works on cellular, one command, iOS app available. Removes the ATS problem and the need for `.local`. | Tailscale account; both devices on the tailnet; free personal plan |
| Tailscale Funnel | same | same | same | Public URL with no Tailscale app on the phone | Public internet exposure: then the bearer token is the only gate |
| Plain Tailscale IP (`http://100.x`) + `NSAllowsArbitraryLoads` | (what the forks did) | n/a | n/a | Works | Disables ATS for the whole app; token sent in clear text |
| Cloudflare Tunnel | github.com/cloudflare/cloudflared | n/a (not checked) | Apache-2.0 | Public HTTPS and WSS | Public exposure; needs a domain or a quick-tunnel URL that changes |

**Pick: Tailscale Serve** (`tailscale serve --bg 18790`). Keep `NSAllowsLocalNetworking` for
LAN `.local` use. Don't copy the forks' `NSAllowsArbitraryLoads`. Have the app store a full base
URL (`https://mac.tailnet.ts.net`) instead of host and port, and derive `wss://` from it.

---

## 5. Speaker verification on iOS, on-device

| Candidate | Link | Stars / last push | Licence | Fit | Gaps |
|---|---|---|---|---|---|
| **FluidAudio `CampPlusEmbedder`** (Swift, CoreML/ANE) | github.com/FluidInference/FluidAudio | 3.4k / 2026-12-08 | Apache-2.0 (models mostly MIT/Apache) | SwiftPM, iOS 17+ (matches our target). `embed(audio: [Float])` gives a 192-d L2-normalised CAM++ embedding for 16 kHz mono, and `CampPlusEmbedder.cosine(a,b)` scores two of them. The source says "Use cosine similarity between embeddings for speaker verification". Runs on the Neural Engine; models download on first use. The same package has Silero VAD and Parakeet ASR if we drop `SFSpeechRecognizer` later. | Marked **Beta**; no published EER for this conversion. The threshold is ours to tune (its diarizer defaults to cosine *distance* 0.65 for "same speaker"). |
| **sherpa-onnx** speaker embedding (C++ with Swift wrapper) | github.com/k2-fsa/sherpa-onnx | 16.5k / 2026-12-08 | Apache-2.0 | `SherpaOnnxSpeakerEmbeddingExtractorWrapper` plus cosine (`swift-api-examples/compute-speaker-embeddings.swift`). Many models on release tag `speaker-recongition-models`: `wespeaker_en_voxceleb_resnet34_LM.onnx` 26 MB, `3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx` 29 MB, `nemo_en_titanet_small.onnx` 40 MB. Fully offline, no key. | No SwiftPM package: build `sherpa-onnx.xcframework` with `build-ios.sh` and add a bridging header. CPU ONNX Runtime, not the ANE. |
| **Picovoice Eagle** | github.com/Picovoice/eagle | 60 / 2026-12-07 | Apache-2.0 (SDK); engine needs an AccessKey | Purpose-built: `EagleProfiler.enroll(pcm:)` until 100%, then `Eagle.process(pcm:speakerProfiles:)` gives live scores. iOS 16+, SPM or CocoaPods; Picovoice benchmarks it against pyannote and SpeechBrain. | An **AccessKey is required, and it needs internet to validate** ("even though the speaker recognition is running 100% offline"). Free Console signup with usage limits; renewal goes through "Enterprise Sales". Closed engine. |
| Apple built-ins | n/a | n/a | n/a | n/a | No public speaker-verification API (`SFSpeechRecognizer` and SoundAnalysis don't identify speakers) |

Enrollment and latency (vendor figures are thin, so treat these as a test plan):

- Neither Picovoice's docs nor its benchmark page publish enrollment seconds, EER or false-reject
  rates as text. The benchmark code is at github.com/Picovoice/speaker-recognition-benchmark.
- For embedding models (CAM++, ResNet34), the usual setup is to enroll 3–5 utterances of
  3–5 s each and average the embeddings. Score each push-to-talk utterance (≥1.5 s) when it
  ends. Embedding one utterance on-device is tens of ms.
- Enroll **through the same mic path** used live (glasses Bluetooth HFP is narrow-band) or
  false rejects rise.
- Tune the threshold on Edouard's own recordings plus a few other voices, and log scores.

**Pick: FluidAudio `CampPlusEmbedder`.**

- **Why:** Swift-native SPM, Apache-2.0, ANE, no key and no network check, an actively
  maintained repo, and iOS 17 matches our target.
- **Fallback:** sherpa-onnx with `wespeaker_en_voxceleb_resnet34_LM`, if the beta CAM++
  conversion scores poorly. That costs an xcframework build.
- **Rejected:** Eagle, because of the AccessKey and its online validation.

---

## 6. Running the Bun server + Claude Code on Windows

Facts:

- **Bun** supports Windows 10 1809+ on x64 (needs SSE4.2) and ARM64:
  `powershell -c "irm bun.sh/install.ps1|iex"` (https://bun.com/docs/installation).
- **Claude Code** runs natively on Windows 10 1809+ (`irm https://claude.ai/install.ps1 | iex`,
  or `winget install Anthropic.ClaudeCode`). Git for Windows is optional and gives the Bash
  tool; without it, Claude Code uses PowerShell. Sandboxing needs WSL 2.
  (https://code.claude.com/docs/en/setup)
- The channels docs set no OS limit, and Bun, Node and Deno all work. Custom channels still
  need `claude --dangerously-load-development-channels server:visionclaude` during the
  research preview, interactively only (https://code.claude.com/docs/en/channels-reference).
- **mDNS:** Windows 10 1703+ resolves `.local` natively without Bonjour. It tries LLMNR first,
  and there are reports of 22H2 not receiving mDNS replies
  (https://techcommunity.microsoft.com/blog/networkingblog/mdns-in-the-enterprise/3275777,
  https://ctrl.blog/entry/windows-mdns-dnssd).
  - What matters here is the reverse: the **iPhone resolving the PC's name**. Whether Windows
    advertises its own hostname reliably is not documented; treat it as unreliable.
  - The Windows firewall must also allow inbound TCP 18790 on the Private profile, because
    the server binds `0.0.0.0`.
- Code issues found:
  - `server.ts:534` calls `Bun.spawn(['open', url])`, which fails on Windows.
    Quentin1312/visionclaude and giovan-o/visionclaude already fixed it with
    `cmd /c start "" url` / `xdg-open`, wrapped in try/catch.
  - `server.ts:415` calls `osascript`, which is mac-only (dylancaponi/visionclaude removed
    that iMessage endpoint).
  - `setup.sh` is bash-only.
  - The iPhone app still needs a Mac (or CI) to build: several forks added an unsigned-IPA
    GitHub Actions workflow to sideload from Windows.

| Candidate | Link | Stars / last push | Licence | Fit | Gaps |
|---|---|---|---|---|---|
| **Bun on native Windows** | github.com/oven-sh/bun | 97.4k / 2026-12-08 | MIT (NOASSERTION in API) | Officially supported; `Bun.serve` and WebSockets are the same API | The docs don't list Windows-specific caveats for `Bun.serve` |
| **Claude Code on native Windows** (+ Git for Windows) | code.claude.com/docs/en/setup | 158.5k / 2026-12-08 | proprietary | Official; channels need no OS-specific feature | No sandboxing without WSL 2 |
| WSL 2 for both | same | n/a | n/a | Linux toolchain; `setup.sh` runs | WSL 2's NAT hides the port from the LAN (needs mirrored networking or a portproxy); Tailscale on the Windows host avoids that |
| **Tailscale MagicDNS** instead of `.local` | tailscale.com/kb/1312/serve | see §4 | BSD-3 | The same `https://pc.tailnet.ts.net` works for a Mac or Windows host, on LAN or cellular, and makes mDNS moot | Tailscale on both devices |

**Pick: native Windows with Bun + Claude Code, reached through Tailscale Serve (same as §4),
not `.local`.**

- Port the forks' cross-platform `open` fix.
- Guard the `osascript` path with `process.platform === 'darwin'`.
- Ship a `setup.ps1` next to `setup.sh` (or make setup a `bun` script, which runs on both).

---

## Other forks and similar projects worth borrowing from

The upstream has 46 forks. These are the ones ahead of upstream `main` (GitHub compare API):

| Fork | What it already solved | Relevant to |
|---|---|---|
| jkm169/visionclaude | ATS for Tailscale TTS downloads (via `NSAllowsArbitraryLoads`); voice clips sent inline over the WebSocket; fixes for silent and duplicate replies | §3, §4 |
| Richard1611/visionclaude | Free Edge TTS fallback when there is no ElevenLabs key; local-voice fallback when remote audio fails; ATS for Tailscale IPs | §3, §4 |
| Quentin1312/visionclaude | Cross-platform dashboard open (Windows/Linux); broadcast only to the newest WS client (stops duplicate voice); DAT SDK 1.1.0 port | §6 |
| giovan-o/visionclaude | Windows `start`; unsigned IPA CI "sideload from Windows"; DAT 1.1 port (DeviceSession/addCamera, Wi-Fi streaming plist and hotspot entitlement) | §6 |
| aabdurmohammed-source/visionclaude | Hands-free "hey claude" wake phrase; on-demand glasses camera (streams only while grabbing a frame, saves battery); background keep-alive; reconnect-loop fix; DAT 1.0.1 port | §2 (pull-on-demand), §5 context |
| dylancaponi/visionclaude | Channel-server security fixes; removed the iMessage endpoint; DAT 1.1.0 port | §6 |

Similar projects (not forks):

| Project | Stars / last push | Licence | Notes |
|---|---|---|---|
| Intent-Lab/VisionClaw | 2.7k / 2026-10-21 | NOASSERTION | Gemini Live + OpenClaw on Meta glasses |
| Turbo1123/turbometa-rayban-ai | 555 | MIT | |
| GhanshyamPaunikar/rayban-meta-god-mode | 42 | MIT | Wake word, Mac control |
| ethanpaschkes/meta-glasses-voice-bridge | 7 | MIT | DAT iOS app + local listener routed through Claude |
| WiseOnion/glasses-solver | | | Glasses photo → Claude → spoken answer |

None of these downsample frames, verify the speaker, or stream TTS. Our picks above remain the
reuse path.

## Picks at a glance

| # | Need | Pick | Licence |
|---|---|---|---|
| 1 | Downscale and encode | Core Image (`CVPixelBuffer`) / `preparingThumbnail` or ImageIO (`UIImage`), long edge 1280 by default, JPEG 0.7, shared `CIContext` | Apple SDK |
| 2 | Look tool | A `look` MCP tool in `channel/server.ts` returning `{type:'image'}` content, following evalstate/mcp-webcam | (pattern from MIT) |
| 3 | Streaming TTS | Plain `fetch` to ElevenLabs `/stream` (`eleven_v4_turbo`, fallback `eleven_flash_v2_5`), piped via a `/tts/<id>` route; iOS plays it with dimitris-c/AudioStreaming | MIT |
| 4 | Remote access | `tailscale serve --bg 18790` → `https://` / `wss://` on `*.ts.net`; no ATS exception | BSD-3 client |
| 5 | Speaker verification | FluidAudio `CampPlusEmbedder` (SPM, ANE); fallback sherpa-onnx | Apache-2.0 |
| 6 | Windows | Native Bun + Claude Code, reached over Tailscale; port the forks' `open` fix, guard `osascript`, add a cross-platform setup | MIT / proprietary |
