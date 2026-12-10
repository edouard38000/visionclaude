package com.claudevision.android.net

import com.claudevision.android.core.ChannelConfig
import com.claudevision.android.core.ChatRequest
import com.claudevision.android.core.ChatResponse
import com.claudevision.android.core.GatewayConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.Base64
import java.util.concurrent.TimeUnit

/** A gateway answer that was not 200. [statusCode] 0: no answer at all. */
class GatewayException(val statusCode: Int, message: String) : IOException(message)

/** Gateway mode (iOS ClaudeBridge REST half): /chat, and /config for the Brain picker (#30). */
class GatewayClient(
    @Volatile var config: ChannelConfig,
    private val http: OkHttpClient = defaultHttp,
) {
    private var conversationId: String? = null
    private val json = Json { ignoreUnknownKeys = true }
    private val jsonType = "application/json".toMediaType()

    suspend fun chat(text: String, images: List<ByteArray>): ChatResponse {
        val body = ChatRequest(text, images.map { Base64.getEncoder().encodeToString(it) }, conversationId)
        val response = json.decodeFromString(ChatResponse.serializer(), post(config.chatUrl, json.encodeToString(ChatRequest.serializer(), body), timeoutSeconds = 60))
        conversationId = response.conversation_id
        return response
    }

    suspend fun fetchConfig(): GatewayConfig = json.decodeFromString(GatewayConfig.serializer(), get(config.configUrl))

    /** Makes the gateway answer with Brain [name] from the next message on. */
    suspend fun useBrain(name: String) {
        post(config.configUrl, buildJsonObject { put("brain", name) }.toString(), timeoutSeconds = 5)
    }

    fun resetConversation() {
        conversationId = null
    }

    private suspend fun get(url: String): String = call(Request.Builder().url(url).get(), timeoutSeconds = 5)

    private suspend fun post(url: String, body: String, timeoutSeconds: Long): String =
        call(Request.Builder().url(url).post(body.toRequestBody(jsonType)), timeoutSeconds)

    private suspend fun call(builder: Request.Builder, timeoutSeconds: Long): String = withContext(Dispatchers.IO) {
        config.authHeaders.forEach { (name, value) -> builder.header(name, value) }
        val client = http.newBuilder().callTimeout(timeoutSeconds, TimeUnit.SECONDS).build()
        client.newCall(builder.build()).execute().use { response ->
            val text = response.body?.string().orEmpty()
            if (response.code != 200) throw GatewayException(response.code, text)
            text
        }
    }

    companion object {
        val defaultHttp: OkHttpClient = OkHttpClient()
    }
}
