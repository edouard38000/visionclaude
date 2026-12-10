package com.claudevision.android.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put

/** What the channel server sends on the WebSocket (channel/phones.ts). */
sealed class ChannelMessage {
    data class Status(val status: String) : ChannelMessage()
    /** Claude's answer; [audioUrl] is the full Reply voice URL with the token, if any. */
    data class Reply(val text: String, val audioUrl: String?) : ChannelMessage()
    data class Thinking(val text: String) : ChannelMessage()
    data class Look(val request: FrameRequest) : ChannelMessage()

    companion object {
        fun parse(text: String, config: ChannelConfig): ChannelMessage? {
            val json = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull() ?: return null
            return when (json.string("type")) {
                "status" -> Status(json.string("status") ?: "")
                "reply" -> Reply(json.string("text") ?: "", json.string("audio_url")?.let(config::fileUrl))
                "thinking" -> Thinking(json.string("text") ?: "")
                "frame_request" -> FrameRequest.from(json)?.let(::Look)
                else -> null
            }
        }

        /** One Utterance, text only: a Frame goes only when Claude looks. */
        fun utterance(text: String, source: String, id: String = "android-${System.currentTimeMillis()}"): String =
            buildJsonObject {
                put("id", id)
                put("text", text)
                put("source", source)
            }.toString()
    }
}
