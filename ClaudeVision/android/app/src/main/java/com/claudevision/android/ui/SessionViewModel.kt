package com.claudevision.android.ui

import android.app.Activity
import android.app.Application
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.viewModelScope
import com.claudevision.android.core.AppSettings
import com.claudevision.android.core.BrainChoice
import com.claudevision.android.core.BrainRouter
import com.claudevision.android.core.ChannelMessage
import com.claudevision.android.core.ChatResponse
import com.claudevision.android.core.FrameRequest
import com.claudevision.android.core.OfferedBrain
import com.claudevision.android.core.attempt
import com.claudevision.android.glasses.Frame
import com.claudevision.android.glasses.Glasses
import com.claudevision.android.glasses.Look
import com.claudevision.android.glasses.MetaGlasses
import com.claudevision.android.glasses.PhoneCamera
import com.claudevision.android.net.ChannelClient
import com.claudevision.android.net.GatewayClient
import com.claudevision.android.net.GatewayException
import com.claudevision.android.voice.GlassesAudioRoute
import com.claudevision.android.voice.ReplyVoice
import com.claudevision.android.voice.SpeechInput
import com.claudevision.android.voice.SystemVoice
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.io.IOException
import java.lang.ref.WeakReference

/** One line of the conversation on screen. */
data class Line(val fromUser: Boolean, val text: String)

enum class Connection { DISCONNECTED, CONNECTING, CONNECTED }
enum class Phase { IDLE, LISTENING, THINKING, SPEAKING }

data class SessionState(
    val connection: Connection = Connection.DISCONNECTED,
    val phase: Phase = Phase.IDLE,
    /** The person pressed Mute: the mic waits for Listen, or for the next Connect. */
    val muted: Boolean = false,
    /** The Brain answering now; null before connecting. */
    val activeBrain: BrainChoice? = null,
    val partial: String = "",
    val transcript: List<Line> = emptyList(),
    val error: String? = null,
    val offeredBrains: List<OfferedBrain> = emptyList(),
) {
    /** One message at a time: the next one waits for the Reply. */
    val canSend: Boolean get() = phase != Phase.THINKING

    /** The mic comes back by itself after a connect and after each Reply, but not after Mute. */
    val listensAgain: Boolean get() = connection == Connection.CONNECTED && phase == Phase.IDLE && !muted
}

/** The channel is lost (#56): tried again, or given up, and then [error] says why. */
fun SessionState.afterLoss(retrying: Boolean, error: String): SessionState = when {
    connection == Connection.DISCONNECTED -> this // Disconnect was pressed first.
    retrying -> copy(connection = Connection.CONNECTING, phase = if (phase == Phase.SPEAKING) phase else Phase.IDLE, partial = "")
    else -> copy(connection = Connection.DISCONNECTED, phase = Phase.IDLE, error = error)
}

/** The gateway's [answer] to which Brains it has. None is only an error in Gateway mode: the channel has no /config (#57). */
fun SessionState.withBrains(answer: Result<List<OfferedBrain>>, gatewayMode: Boolean): SessionState = copy(
    offeredBrains = answer.getOrDefault(emptyList()),
    error = answer.exceptionOrNull()?.takeIf { gatewayMode }?.let { "Gateway /config unreachable: ${it.message}" } ?: error,
)

/**
 * The session (iOS SessionViewModel): connects to the chosen Brain, turns each
 * Utterance into a message, voices each Reply, answers every Look with a Frame
 * from the active Glasses, and falls back along the Brain order (#30).
 */
class SessionViewModel(app: Application) : AndroidViewModel(app) {
    private val store = SettingsStore(app)
    private val _settings = MutableStateFlow(store.load())
    val settings: StateFlow<AppSettings> = _settings.asStateFlow()
    private val _state = MutableStateFlow(SessionState())
    val state: StateFlow<SessionState> = _state.asStateFlow()

    private var owner = WeakReference<LifecycleOwner>(null)
    private val phoneCamera = PhoneCamera(app) { owner.get() }
    val meta = MetaGlasses(app)
    private val audioRoute = GlassesAudioRoute(app)
    private val systemVoice = SystemVoice(app)
    private val replyVoice = ReplyVoice(app, systemVoice)

    /** All that a session has under way. It ends with the session, or it could turn the mic or the camera on again. */
    private val work = CoroutineScope(viewModelScope.coroutineContext + SupervisorJob(viewModelScope.coroutineContext[Job]))

    private val channel = ChannelClient(
        _settings.value.channel,
        onLost = { retrying -> work.launch { onChannelLost(retrying) } },
    ) { message ->
        work.launch { onChannel(message) }
    }
    private val gateway = GatewayClient(_settings.value.channel)
    private val speech = SpeechInput(
        app,
        onPartial = { text -> _state.update { it.copy(partial = text) } },
        onUtterance = { text -> work.launch { handleUtterance(text) } },
        onError = { message -> showError(message); _state.update { it.copy(phase = Phase.IDLE) } },
    )

    private var unreachable = mutableSetOf<BrainChoice>()
    private var connectWatch: Job? = null

    val glasses: Glasses get() = if (_settings.value.glasses == AppSettings.GLASSES_META) meta else phoneCamera
    private val brainOrder: List<BrainChoice>
        get() = BrainRouter.order(_settings.value.brain, _settings.value.brainOrder, _state.value.offeredBrains)

    fun attach(lifecycleOwner: LifecycleOwner) {
        owner = WeakReference(lifecycleOwner)
    }

    fun updateSettings(change: (AppSettings) -> AppSettings) {
        val next = change(_settings.value)
        _settings.value = next
        store.save(next)
        // Half typed: a session that is on keeps the last Address and Port that can work.
        if (next.channel.problem != null) return
        channel.config = next.channel
        gateway.config = next.channel
    }

    // MARK: - Connect

    fun connect() {
        val s = _settings.value
        if (!s.isComplete) {
            showError("Put in the Address and Channel Token of your computer in Settings")
            return
        }
        _state.update { it.copy(connection = Connection.CONNECTING, muted = false, error = null) }
        unreachable = mutableSetOf()
        speech.pauseMillis = (s.speechPauseSeconds * 1000).toLong()
        work.launch {
            startGlasses()
            when (s.brain) {
                BrainChoice.ClaudeCode -> connectChannel()
                is BrainChoice.Gateway -> connectGatewayBrain()
                BrainChoice.Phone -> noBrainLeft()
            }
        }
    }

    private fun connectChannel() {
        connectWatch?.cancel()
        connectWatch = work.launch {
            delay(CONNECT_TIMEOUT_MS)
            if (!channel.isConnected.value) showError(cantReachChannel())
        }
        channel.connect()
    }

    /** The mic waits while the channel is tried again; after the last attempt everything stops, as with Disconnect. */
    private fun onChannelLost(retrying: Boolean) {
        _state.update { it.afterLoss(retrying, cantReachChannel()) }
        if (retrying) speech.stop() else disconnect()
    }

    private fun cantReachChannel(): String =
        "Can't reach Claude Code at ${channel.config.baseUrl}. Is the channel running, and the Address, Port and Channel Token right?"

    private suspend fun startGlasses() {
        val g = glasses
        if (g.isWearable) audioRoute.useHeadset() else audioRoute.usePhone()
        attempt { g.start() }.onFailure { showError("${g.name}: ${it.message}") }
    }

    fun disconnect() {
        stopDevices()
        channel.disconnect()
        gateway.resetConversation()
        _state.update { it.copy(connection = Connection.DISCONNECTED, phase = Phase.IDLE, activeBrain = null, partial = "") }
    }

    /** Microphone, voice and camera off: none of them stays on once the session is over. */
    private fun stopDevices() {
        work.coroutineContext.cancelChildren()
        speech.stop()
        replyVoice.stop()
        phoneCamera.stop()
        meta.stop()
        audioRoute.usePhone()
    }

    fun selectGlasses(id: String) {
        val sessionOn = _state.value.connection != Connection.DISCONNECTED
        glasses.stop()
        updateSettings { it.copy(glasses = id) }
        if (sessionOn) work.launch { startGlasses() }
    }

    fun registerMeta(activity: Activity) = meta.register(activity)

    // MARK: - Channel (Claude Code)

    private fun onChannel(message: ChannelMessage) {
        if (_state.value.connection == Connection.DISCONNECTED) return // Disconnect was pressed first.
        when (message) {
            is ChannelMessage.Status -> if (message.status == "connected") {
                connectWatch?.cancel()
                _state.update { it.copy(connection = Connection.CONNECTED, activeBrain = BrainChoice.ClaudeCode, error = null) }
                listenAgain()
            }
            is ChannelMessage.Reply -> speakReply(message.text, message.audioUrl)
            is ChannelMessage.Thinking -> _state.update { it.copy(phase = Phase.THINKING) }
            is ChannelMessage.Look -> answerLook(message.request)
        }
    }

    /**
     * Look: a Frame from the active Glasses at the usual size or, for a high-detail
     * request, the high-detail size (the usual one if that fails). No Frame: a
     * no-Frame answer, so the server falls back to the newest it has.
     */
    private fun answerLook(request: FrameRequest) {
        val g = glasses
        val s = _settings.value
        work.launch {
            var frame: Frame? = null
            var sent = FrameRequest.Detail.NORMAL
            if (request.detail == FrameRequest.Detail.HIGH) {
                frame = attempt { Look.frame(g, request.longEdge(s.frameLongEdge), s.jpegQuality) }.getOrNull()
                if (frame != null) sent = FrameRequest.Detail.HIGH
            }
            if (frame == null) frame = attempt { Look.frame(g, s.frameLongEdge, s.jpegQuality) }.getOrNull()
            channel.sendFrame(request, frame?.jpeg, frame?.source ?: g.channelSource, sent)
        }
    }

    // MARK: - Utterances

    /** The Listen button. */
    fun startListening() {
        if (_state.value.phase != Phase.IDLE) return
        speech.start()
        _state.update { it.copy(phase = Phase.LISTENING, muted = false) }
    }

    /** The Mute button. */
    fun stopListening() {
        speech.stop()
        _state.update { it.copy(phase = Phase.IDLE, muted = true, partial = "") }
    }

    private fun listenAgain() {
        if (_state.value.listensAgain) startListening()
    }

    /** Sends typed words; false when it can't yet, and then they have to stay on screen. */
    fun sendText(text: String): Boolean {
        if (!_state.value.canSend) return false
        work.launch { handleUtterance(text) }
        return true
    }

    private suspend fun handleUtterance(raw: String) {
        val text = raw.trim()
        if (text.isEmpty() || !_state.value.canSend) return
        speech.stop()
        replyVoice.stop()
        _state.update { it.copy(transcript = it.transcript + Line(true, text), partial = "", phase = Phase.THINKING, error = null) }

        when (_state.value.activeBrain) {
            BrainChoice.ClaudeCode -> {
                // Text only: Claude calls look when it needs to see.
                if (!channel.sendUtterance(text, glasses.channelSource)) {
                    showError("Not connected to Claude Code")
                    resumeListening()
                }
            }
            is BrainChoice.Gateway -> {
                // The gateway has no look tool: a Frame rides along with the message.
                val s = _settings.value
                val frame = attempt { Look.frame(glasses, s.frameLongEdge, s.jpegQuality) }.getOrNull()
                val response = gatewayReply(text, listOfNotNull(frame?.jpeg))
                if (response != null) speakReply(response.text, null) else resumeListening()
            }
            BrainChoice.Phone, null -> {
                noBrainLeft()
                resumeListening()
            }
        }
    }

    private fun speakReply(text: String, audioUrl: String?) {
        _state.update { it.copy(transcript = it.transcript + Line(false, text), phase = Phase.SPEAKING) }
        speech.stop()
        replyVoice.play(
            text = text,
            audioUrl = audioUrl,
            headers = _settings.value.channel.authHeaders,
            online = isOnline(),
            onGlasses = glasses.isWearable && audioRoute.active,
        ) { resumeListening() }
    }

    private fun resumeListening() {
        _state.update { it.copy(phase = Phase.IDLE) }
        listenAgain()
    }

    // MARK: - Gateway Brains and fallback (#30)

    suspend fun refreshBrains() {
        val answer = attempt { gateway.fetchConfig().brains.orEmpty() }
        _state.update { it.withBrains(answer, gatewayMode = _settings.value.brain is BrainChoice.Gateway) }
    }

    private suspend fun connectGatewayBrain() {
        val offered = attempt { gateway.fetchConfig().brains.orEmpty() }.getOrDefault(emptyList())
        _state.update { it.copy(offeredBrains = offered) }
        val chosen = _settings.value.brain
        // The chosen Brain is tried first even when /config could not list it.
        if (chosen is BrainChoice.Gateway && offered.none { it.name == chosen.name }) unreachable += chosen
        val first = BrainRouter.next(brainOrder, null, unreachable, offered)
        if (first is BrainChoice.Gateway && attempt { gateway.useBrain(first.name) }.isSuccess) {
            gatewayReady(first)
            if (first != chosen) noteFallback(chosen, first)
            return
        }
        if (first is BrainChoice.Gateway) unreachable += first
        switchToNextBrain(first)
    }

    private fun gatewayReady(brain: BrainChoice) {
        _state.update { it.copy(connection = Connection.CONNECTED, activeBrain = brain, error = null) }
        listenAgain()
    }

    private suspend fun gatewayReply(text: String, images: List<ByteArray>): ChatResponse? {
        var current = _state.value.activeBrain ?: return null
        while (true) {
            try {
                val response = gateway.chat(text, images)
                response.brain?.let { name -> _state.update { it.copy(activeBrain = BrainChoice.Gateway(name)) } }
                return response
            } catch (e: IOException) {
                currentCoroutineContext().ensureActive() // After Disconnect no other Brain is asked.
                val status = (e as? GatewayException)?.statusCode
                if (!BrainRouter.shouldFallBack(status)) {
                    showError(e.message ?: "Gateway error $status")
                    return null
                }
                unreachable += current
                val next = switchToNextBrain(current) ?: return null
                noteFallback(current, next)
                current = next
            }
        }
    }

    /** Moves the gateway to the next Brain of the order that takes the switch; null when none is left. */
    private suspend fun switchToNextBrain(after: BrainChoice): BrainChoice? {
        var from = after
        while (true) {
            when (val next = BrainRouter.next(brainOrder, from, unreachable, _state.value.offeredBrains)) {
                is BrainChoice.Gateway -> {
                    if (attempt { gateway.useBrain(next.name) }.isSuccess) {
                        gatewayReady(next)
                        return next
                    }
                    unreachable += next
                    from = next
                }
                // One Address serves the channel or the gateway: no switch mid-session.
                BrainChoice.ClaudeCode -> {
                    unreachable += next
                    from = next
                }
                BrainChoice.Phone -> {
                    noBrainLeft()
                    return null
                }
            }
        }
    }

    private fun noteFallback(from: BrainChoice, to: BrainChoice) {
        _state.update { it.copy(transcript = it.transcript + Line(false, "${from.label} can't be reached: ${to.label} answers now.")) }
    }

    /** Phone-only is the last resort; Android has no on-device Brain yet (iOS #32 is MLX). */
    private fun noBrainLeft() {
        stopDevices()
        _state.update { it.copy(activeBrain = BrainChoice.Phone, connection = Connection.DISCONNECTED) }
        showError("No Brain can answer: the computer can't be reached, and phone-only isn't on Android yet.")
    }

    // MARK: - Helpers

    private fun showError(message: String) {
        _state.update { it.copy(error = message) }
    }

    fun dismissError() = _state.update { it.copy(error = null) }

    private fun isOnline(): Boolean {
        val cm = getApplication<Application>().getSystemService(ConnectivityManager::class.java)
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    override fun onCleared() {
        disconnect()
        replyVoice.release()
        systemVoice.shutdown()
    }

    private companion object {
        const val CONNECT_TIMEOUT_MS = 10_000L
    }
}
