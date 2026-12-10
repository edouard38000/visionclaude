package com.claudevision.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Same cases as the iOS ClaudeConfigTests: one Address field, the same URLs. */
class ChannelConfigTest {
    private fun config(address: String, port: Int = 18790, token: String = "abc") =
        ChannelConfig(address = address, port = port, channelToken = token)

    @Test fun aBareHostUsesHttpAndWsOnThePort() {
        val c = config("mac.local")
        assertEquals("http://mac.local:18790", c.baseUrl)
        assertEquals("ws://mac.local:18790/ws?token=abc", c.wsUrl)
        assertEquals("http://mac.local:18790/upload", c.uploadUrl)
        assertFalse(c.addressHasScheme)
    }

    @Test fun anIpAddressUsesThePort() {
        assertEquals("http://100.101.102.103:18790", config("100.101.102.103").baseUrl)
    }

    @Test fun aBareHostWithItsOwnPortKeepsIt() {
        assertEquals("http://mac.local:8790", config("mac.local:8790").baseUrl)
    }

    @Test fun anHttpsTailscaleAddressMakesEveryUrlSecure() {
        val c = config("https://mac.tail1234.ts.net")
        assertEquals(Endpoint(secure = true, host = "mac.tail1234.ts.net", port = null), c.endpoint)
        assertEquals("https://mac.tail1234.ts.net", c.baseUrl)
        assertEquals("wss://mac.tail1234.ts.net/ws?token=abc", c.wsUrl)
        assertEquals("https://mac.tail1234.ts.net/upload", c.uploadUrl)
        assertEquals("https://mac.tail1234.ts.net/chat", c.chatUrl)
        assertEquals("https://mac.tail1234.ts.net/health", c.healthUrl)
        assertEquals("https://mac.tail1234.ts.net/config", c.configUrl)
        assertTrue(c.addressHasScheme)
    }

    @Test fun aWssAddressGivesHttpsForHttpCalls() {
        val c = config("wss://mac.tail1234.ts.net", token = "")
        assertEquals("https://mac.tail1234.ts.net", c.baseUrl)
        assertEquals("wss://mac.tail1234.ts.net/ws", c.wsUrl)
    }

    @Test fun anHttpsAddressKeepsItsOwnPortAndIgnoresPort() {
        val c = config("https://mac.tail1234.ts.net:8443", port = 1, token = "")
        assertEquals("https://mac.tail1234.ts.net:8443", c.baseUrl)
        assertEquals("wss://mac.tail1234.ts.net:8443/ws", c.wsUrl)
    }

    @Test fun anHttpAddressWithoutAPortUsesThePort() {
        assertEquals("ws://mac.local:8790/ws", config("http://mac.local", port = 8790, token = "").wsUrl)
    }

    @Test fun pastedAddressesAreTidied() {
        val c = config("  HTTPS://mac.tail1234.ts.net/ \n", token = "")
        assertEquals("https://mac.tail1234.ts.net", c.baseUrl)
        assertEquals("wss://mac.tail1234.ts.net/ws", c.wsUrl)
    }

    @Test fun fileUrlCarriesTheTokenWithPlusEscaped() {
        val c = config("https://mac.tail1234.ts.net", token = "a+b")
        assertEquals("https://mac.tail1234.ts.net/files/a.mp3?token=a%2Bb", c.fileUrl("/files/a.mp3"))
        assertEquals("https://mac.tail1234.ts.net/voice/42?token=a%2Bb", c.fileUrl("/voice/42"))
    }

    @Test fun fileUrlWithoutATokenHasNoQuery() {
        assertEquals("http://mac.local:8790/files/a.mp3", config("mac.local", port = 8790, token = "").fileUrl("/files/a.mp3"))
    }

    @Test fun bearerHeaderOnlyWithAToken() {
        assertEquals(mapOf("Authorization" to "Bearer abc"), config("mac.local").authHeaders)
        assertEquals(emptyMap<String, String>(), config("mac.local", token = "").authHeaders)
    }
}
