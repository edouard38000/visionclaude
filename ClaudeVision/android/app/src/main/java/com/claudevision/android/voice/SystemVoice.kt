package com.claudevision.android.voice

import android.content.Context
import android.media.AudioAttributes
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.UUID

/** The phone's own text-to-speech: the Reply voice's fallback, no network needed. */
class SystemVoice(context: Context) {
    private var ready = false
    private var pending: Triple<String, Boolean, () -> Unit>? = null
    private val done = mutableMapOf<String, () -> Unit>()
    private val tts: TextToSpeech = TextToSpeech(context.applicationContext) { status ->
        ready = status == TextToSpeech.SUCCESS
        pending?.let { (text, onGlasses, then) -> pending = null; speak(text, onGlasses, then) }
    }

    init {
        tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) = Unit
            override fun onDone(utteranceId: String?) = finish(utteranceId)
            @Deprecated("Deprecated in Java") override fun onError(utteranceId: String?) = finish(utteranceId)
            override fun onStop(utteranceId: String?, interrupted: Boolean) = finish(utteranceId)
        })
    }

    private fun finish(id: String?) {
        val then = synchronized(done) { done.remove(id) } ?: return
        then()
    }

    /** Speaks [text]; [then] runs when it ends (on a TTS thread). */
    fun speak(text: String, onGlasses: Boolean = false, then: () -> Unit = {}) {
        if (!ready) {
            pending = Triple(text, onGlasses, then)
            return
        }
        tts.setAudioAttributes(VoiceAudio.attributes(onGlasses))
        val id = UUID.randomUUID().toString()
        synchronized(done) { done[id] = then }
        tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, id)
    }

    fun stop() {
        pending = null
        tts.stop()
    }

    fun shutdown() = tts.shutdown()
}

/** Speech on the phone speaker, or on the glasses' headset route (voice-communication usage). */
object VoiceAudio {
    fun attributes(onGlasses: Boolean): AudioAttributes = AudioAttributes.Builder()
        .setUsage(if (onGlasses) AudioAttributes.USAGE_VOICE_COMMUNICATION else AudioAttributes.USAGE_ASSISTANT)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
}
