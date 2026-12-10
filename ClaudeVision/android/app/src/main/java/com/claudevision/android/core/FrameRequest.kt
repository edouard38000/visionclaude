package com.claudevision.android.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.util.Base64

/**
 * Look: when Claude calls the channel's `look` tool, the server sends
 * `{"type":"frame_request","id":…,"detail":"normal"|"high"}` and the phone answers
 * with a fresh Frame in a `frame` message. No Frame is sent unless Claude looks.
 */
data class FrameRequest(val id: String, val detail: Detail) {
    enum class Detail(val wire: String) { NORMAL("normal"), HIGH("high") }

    /** The long edge the answering Frame is sized to; high detail is never smaller. */
    fun longEdge(normal: Int): Int = when (detail) {
        Detail.NORMAL -> normal
        Detail.HIGH -> maxOf(normal, HIGH_DETAIL_LONG_EDGE)
    }

    /** The `frame` answer. [sent] is the detail of the Frame actually sent. */
    fun answer(jpeg: ByteArray, source: String, sent: Detail? = null): JsonElement = buildJsonObject {
        put("type", "frame")
        put("request_id", id)
        put("detail", (sent ?: detail).wire)
        put("source", source)
        put("image", Base64.getEncoder().encodeToString(jpeg))
    }

    /** The answer when the phone has no Frame: look stops waiting at once. */
    fun noFrameAnswer(): JsonElement = buildJsonObject {
        put("type", "frame")
        put("request_id", id)
        put("image", JsonNull)
    }

    companion object {
        /** Long edge of a high-detail Frame, for small text (as on iOS). */
        const val HIGH_DETAIL_LONG_EDGE = 1920

        fun parse(text: String): FrameRequest? =
            runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull()?.let(::from)

        fun from(json: JsonObject): FrameRequest? {
            if (json.string("type") != "frame_request") return null
            val id = json.string("id")?.takeIf { it.isNotEmpty() } ?: return null
            val detail = Detail.entries.firstOrNull { it.wire == json.string("detail") } ?: Detail.NORMAL
            return FrameRequest(id, detail)
        }
    }
}

internal fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
