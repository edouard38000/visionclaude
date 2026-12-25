#!/usr/bin/env bun
/**
 * VisionClaude Channel for Claude Code.
 *
 * Bridges an iOS app (camera + voice + Meta Ray-Ban glasses) into a running
 * Claude Code session via the MCP channel contract. Messages from the phone
 * arrive over WebSocket/HTTP and are pushed as channel notifications. Claude
 * replies via the reply tool, which forwards back to the iOS app.
 *
 * Supports:
 *  - Text messages (voice transcriptions)
 *  - Image uploads (camera frames, glasses frames)
 *  - Voice + image combo (describe what I see)
 *  - ElevenLabs TTS for voice responses
 *
 * Modules: config (paths, .env), auth (channel token), channel (MCP server,
 * delivery to Claude), tools/ (reply, edit_message), voice (Reply voice),
 * phones (connected phones, wire messages), inbox (deletes old pictures),
 * routes/ (HTTP + WebSocket), platform (macOS-only calls), local (who counts as
 * this computer), activity, log. This file only starts them.
 */

import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import { CHANNEL_TOKEN } from './auth'
import { mcp } from './channel'
import { INBOX_DIR, PORT } from './config'
import { deleteOldPictures } from './inbox'
import { log } from './log'
import { openInBrowser } from './platform'
import { handleRequest, socketHandler } from './routes'
import { voiceEnabled } from './voice'

// Connect MCP over stdio
await mcp.connect(new StdioServerTransport())

deleteOldPictures(INBOX_DIR)

Bun.serve({
  port: PORT,
  hostname: '0.0.0.0', // allow LAN connections from phone
  fetch: handleRequest,
  websocket: socketHandler,
})

log(`🚀 VisionClaude channel running on http://0.0.0.0:${PORT}`)
log(`   WebSocket: ws://localhost:${PORT}/ws`)
log(`   Health:    http://localhost:${PORT}/health`)
log(`   Upload:    POST http://localhost:${PORT}/upload`)
log(`   TTS:       ${voiceEnabled() ? '✅ ElevenLabs configured' : '❌ No ElevenLabs key'}`)
log(``)
log(`   🔐 Channel Token: ${CHANNEL_TOKEN}`)
log(`   Dashboard:  http://localhost:${PORT}`)
log(`   Enter token in iOS app → Settings → Channel Token`)

// Auto-open dashboard in default browser (VISIONCLAUDE_NO_BROWSER=1 skips it, e.g. in tests)
if (!process.env.VISIONCLAUDE_NO_BROWSER) {
  openInBrowser(`http://localhost:${PORT}`)
}
