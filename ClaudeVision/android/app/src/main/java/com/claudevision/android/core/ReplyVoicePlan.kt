package com.claudevision.android.core

/** How one Reply is voiced (iOS ReplyVoice). */
sealed class ReplyVoicePlan {
    /** Stream the Reply voice from the channel's /voice/<id>, the phone's voice if it never starts. */
    data class Stream(val url: String) : ReplyVoicePlan()
    /** The phone's own text-to-speech, no network. */
    data object SystemVoice : ReplyVoicePlan()

    companion object {
        /** How long to wait for the first audio: longer than the server's two 4 s model attempts. */
        const val START_TIMEOUT_MS = 10_000L

        fun choose(audioUrl: String?, online: Boolean): ReplyVoicePlan =
            if (online && audioUrl != null) Stream(audioUrl) else SystemVoice
    }
}
