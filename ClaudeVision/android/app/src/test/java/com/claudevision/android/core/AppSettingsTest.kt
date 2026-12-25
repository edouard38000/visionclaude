package com.claudevision.android.core

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppSettingsTest {
    private val json = Json { ignoreUnknownKeys = true }

    @Test fun defaultsMatchIos() {
        val s = AppSettings()
        assertEquals(BrainChoice.ClaudeCode, s.brain)
        assertEquals(18790, s.port)
        assertEquals(1024, s.frameLongEdge)
        assertEquals(AppSettings.GLASSES_PHONE, s.glasses)
    }

    @Test fun survivesASaveAndLoad() {
        val s = AppSettings(address = "https://mac.tail1234.ts.net", channelToken = "t", brain = BrainChoice.Gateway("ollama"),
            brainOrder = listOf(BrainChoice.Gateway("ollama"), BrainChoice.ClaudeCode), glasses = AppSettings.GLASSES_META)
        assertEquals(s, json.decodeFromString(AppSettings.serializer(), json.encodeToString(AppSettings.serializer(), s)))
    }

    @Test fun olderSavesStillLoad() {
        assertEquals(AppSettings(address = "mac.local"), json.decodeFromString(AppSettings.serializer(), """{"address":"mac.local"}"""))
    }

    @Test fun claudeCodeNeedsAnAddressAndAToken() {
        assertFalse(AppSettings(address = "mac.local").isComplete)
        assertTrue(AppSettings(address = "mac.local", channelToken = "t").isComplete)
        assertTrue(AppSettings(address = "mac.local", brain = BrainChoice.Gateway("ollama")).isComplete)
    }

    @Test fun anAddressOrPortThatCannotWorkIsNotReady() {
        assertFalse(AppSettings(address = "mac local", channelToken = "t").isComplete)
        assertFalse(AppSettings(address = "mac.local", port = 99999, channelToken = "t").isComplete)
        assertFalse(AppSettings(address = "mac.local", port = 99999, brain = BrainChoice.Gateway("ollama")).isComplete)
    }

    @Test fun thePortCanBeDeletedAndRetyped() {
        val empty = AppSettings(address = "mac.local", channelToken = "t").withPort("")
        assertNull(empty.port)
        assertEquals("left empty it is the default", 18790, empty.channel.port)
        assertTrue(empty.isComplete)

        val retyped = listOf("8", "87", "879", "8790").fold(empty) { s, typed -> s.withPort(typed) }
        assertEquals(8790, retyped.channel.port)
    }

    @Test fun aPortTooLongForANumberIsRefusedNotSwappedForTheDefault() {
        for (typed in listOf("1879518790", "99999999999999999999")) {
            assertEquals(typed, ChannelConfig.Problem.PORT, AppSettings(address = "mac.local").withPort(typed).channel.problem)
        }
    }
}
