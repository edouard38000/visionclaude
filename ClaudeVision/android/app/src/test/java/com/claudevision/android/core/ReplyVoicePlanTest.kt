package com.claudevision.android.core

import org.junit.Assert.assertEquals
import org.junit.Test

/** The iOS ReplyVoice rules: stream when there is audio and internet, else the phone's own voice. */
class ReplyVoicePlanTest {
    @Test fun streamsTheReplyVoiceWhenThereIsAudio() {
        assertEquals(ReplyVoicePlan.Stream("https://x/voice/1"), ReplyVoicePlan.choose(audioUrl = "https://x/voice/1", online = true))
    }

    @Test fun noAudioMeansThePhonesOwnVoice() {
        assertEquals(ReplyVoicePlan.SystemVoice, ReplyVoicePlan.choose(audioUrl = null, online = true))
    }

    @Test fun offlineAlwaysUsesThePhonesOwnVoice() {
        assertEquals(ReplyVoicePlan.SystemVoice, ReplyVoicePlan.choose(audioUrl = "https://x/voice/1", online = false))
    }

    @Test fun waitsLongerThanTheServersTwoModelAttempts() {
        assertEquals(10_000L, ReplyVoicePlan.START_TIMEOUT_MS)
    }
}
