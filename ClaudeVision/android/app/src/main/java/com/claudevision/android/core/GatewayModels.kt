package com.claudevision.android.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement

/** The gateway's /chat body (iOS ChatRequest). */
@Serializable
data class ChatRequest(val text: String, val images: List<String>, val conversation_id: String? = null)

@Serializable
data class ToolCallResult(val name: String, val result: JsonElement? = null)

/** The gateway's /chat answer; [brain] is the Brain that answered (#27). */
@Serializable
data class ChatResponse(
    val text: String,
    val tool_calls: List<ToolCallResult> = emptyList(),
    val conversation_id: String,
    val brain: String? = null,
    val frames_skipped: Int? = null,
)

/** The gateway's /config, as far as the app reads it (#30). */
@Serializable
data class GatewayConfig(val brain: String? = null, val brains: List<OfferedBrain>? = null)
