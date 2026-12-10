package com.claudevision.android.core

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
}
