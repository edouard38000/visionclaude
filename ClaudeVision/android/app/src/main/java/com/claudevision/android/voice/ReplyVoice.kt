package com.claudevision.android.voice

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import com.claudevision.android.core.ReplyVoicePlan
import okhttp3.OkHttpClient

/**
 * Voice out (iOS ReplyVoice + StreamedVoicePlayer): plays the Reply voice while it
 * is still arriving from the channel's /voice/<id> (ExoPlayer over OkHttp, the
 * token as a bearer header). If no audio has started within 10 s, or the stream
 * fails before it starts, the reply is spoken with the phone's own voice instead.
 */
@OptIn(UnstableApi::class)
class ReplyVoice(context: Context, private val systemVoice: SystemVoice) {
    private val main = Handler(Looper.getMainLooper())
    private val player = ExoPlayer.Builder(context).build()
    private var started = false
    private var current: (() -> Unit)? = null
    private var fallbackText = ""
    private var onGlasses = false
    private val giveUp = Runnable { if (!started) fallBack() }

    init {
        player.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isPlaying) started = true
            }

            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED) finish()
            }

            override fun onPlayerError(error: PlaybackException) {
                if (started) finish() else fallBack()
            }
        })
    }

    /** Voices one reply; [then] runs on the main thread when it has finished. */
    fun play(text: String, audioUrl: String?, headers: Map<String, String>, online: Boolean, onGlasses: Boolean, then: () -> Unit) {
        stop()
        this.onGlasses = onGlasses
        when (val plan = ReplyVoicePlan.choose(audioUrl, online)) {
            ReplyVoicePlan.SystemVoice -> systemVoice.speak(text, onGlasses) { main.post(then) }
            is ReplyVoicePlan.Stream -> {
                current = then
                fallbackText = text
                started = false
                val source = ProgressiveMediaSource.Factory(
                    OkHttpDataSource.Factory(http).setDefaultRequestProperties(headers),
                ).createMediaSource(MediaItem.fromUri(plan.url))
                player.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(if (onGlasses) C.USAGE_VOICE_COMMUNICATION else C.USAGE_ASSISTANT)
                        .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
                        .build(),
                    !onGlasses,
                )
                player.setMediaSource(source)
                player.prepare()
                player.play()
                main.postDelayed(giveUp, ReplyVoicePlan.START_TIMEOUT_MS)
            }
        }
    }

    private fun fallBack() {
        main.removeCallbacks(giveUp)
        player.stop()
        val then = current ?: return
        current = null
        systemVoice.speak(fallbackText, onGlasses) { main.post(then) }
    }

    private fun finish() {
        main.removeCallbacks(giveUp)
        player.stop()
        val then = current ?: return
        current = null
        then()
    }

    /** Stops whatever is speaking; its completion is dropped. */
    fun stop() {
        main.removeCallbacks(giveUp)
        current = null
        player.stop()
        systemVoice.stop()
    }

    fun release() {
        stop()
        player.release()
    }

    private companion object {
        val http = OkHttpClient()
    }
}
