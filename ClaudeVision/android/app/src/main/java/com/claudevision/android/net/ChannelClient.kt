package com.claudevision.android.net

import com.claudevision.android.core.ChannelConfig
import com.claudevision.android.core.ChannelMessage
import com.claudevision.android.core.FrameRequest
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Channel mode: the WebSocket to the Claude Code session on the computer (iOS
 * ClaudeBridge). Connects to /ws with the Channel Token as a bearer header and
 * ?token=, hands every message it understands to [onMessage] (on OkHttp's thread),
 * sends Utterances and Look answers and pings every 30 s. A lost connection goes to
 * [onLost] and is tried again after each of [retryWaits] (ms). onLost(false): that
 * was the last attempt, nothing more happens until [connect].
 */
class ChannelClient(
    @Volatile var config: ChannelConfig,
    private val http: OkHttpClient = defaultHttp,
    private val retryWaits: List<Long> = listOf(2_000, 4_000, 6_000, 8_000, 10_000),
    private val onLost: (retrying: Boolean) -> Unit,
    private val onMessage: (ChannelMessage) -> Unit,
) {
    private val _isConnected = MutableStateFlow(false)
    val isConnected: StateFlow<Boolean> = _isConnected.asStateFlow()

    private val reconnects = Executors.newSingleThreadScheduledExecutor { Thread(it, "channel-reconnect").apply { isDaemon = true } }
    @Volatile private var socket: WebSocket? = null
    @Volatile private var attempts = 0

    @Synchronized fun connect() {
        attempts = 0
        open()
    }

    private fun open() {
        socket?.cancel()
        socket = null
        _isConnected.value = false
        // OkHttp throws on what it can't send, such as a token with an accent: no connection, but no crash either.
        val request = runCatching {
            Request.Builder().url(config.wsUrl).apply {
                config.authHeaders.forEach { (name, value) -> header(name, value) }
            }.build()
        }.getOrNull() ?: return onLost(false)
        socket = http.newWebSocket(request, listener)
    }

    @Synchronized fun disconnect() {
        socket?.close(1001, null)
        socket = null
        _isConnected.value = false
    }

    /** One Utterance; the Reply comes back as [ChannelMessage.Reply]. */
    fun sendUtterance(text: String, source: String): Boolean =
        socket?.send(ChannelMessage.utterance(text, source)) ?: false

    /** Answers a Look with a Frame, or with none (`jpeg` null) so the server stops waiting. */
    fun sendFrame(request: FrameRequest, jpeg: ByteArray?, source: String, sent: FrameRequest.Detail? = null): Boolean {
        val message = if (jpeg != null) request.answer(jpeg, source, sent) else request.noFrameAnswer()
        return socket?.send(message.toString()) ?: false
    }

    private val listener = object : WebSocketListener() {
        override fun onMessage(webSocket: WebSocket, text: String) {
            if (webSocket !== socket) return
            val message = ChannelMessage.parse(text, config) ?: return
            if (message is ChannelMessage.Status && message.status == "connected") {
                attempts = 0
                _isConnected.value = true
            }
            onMessage(message)
        }

        /** The channel is closing: OkHttp only calls [onClosed] once the phone has closed its side too. */
        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = dropped(webSocket)
        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = dropped(webSocket)
    }

    @Synchronized private fun dropped(webSocket: WebSocket) {
        if (webSocket !== socket) return
        _isConnected.value = false
        val wait = retryWaits.getOrNull(attempts++)
        onLost(wait != null)
        if (wait != null) reconnects.schedule({ retry(webSocket) }, wait, TimeUnit.MILLISECONDS)
    }

    /** Unless Disconnect or a new Connect came first: then [lost] is no longer the socket. */
    @Synchronized private fun retry(lost: WebSocket) {
        if (socket === lost) open()
    }

    companion object {
        val defaultHttp: OkHttpClient = OkHttpClient.Builder()
            .pingInterval(30, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
    }
}
