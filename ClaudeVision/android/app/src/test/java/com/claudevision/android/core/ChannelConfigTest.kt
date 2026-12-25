package com.claudevision.android.core

import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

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

    // What can't be used (#54): OkHttp throws on such an address, which used to crash the app on Connect.

    @Test fun aPortOutside1To65535IsAProblem() {
        for (port in listOf(0, 65536, 1879518790)) assertEquals("port $port", ChannelConfig.Problem.PORT, config("mac.local", port).problem)
        for (port in listOf(1, 65535)) assertNull("port $port", config("mac.local", port).problem)
    }

    @Test fun anAddressWithASpaceIsAProblem() {
        assertEquals(ChannelConfig.Problem.ADDRESS, config("mac local").problem)
        assertEquals(ChannelConfig.Problem.ADDRESS, config("https://mac .tail1234.ts.net").problem)
    }

    @Test fun anAddressWithNoUsableHostOrPortIsAProblem() {
        for (address in listOf("", "https://", "mac..local", "my_mac/chat", "my_mac?a", "my_mac#a", "mac.local:99999", "https://mac.tail1234.ts.net:99999")) {
            assertEquals(address, ChannelConfig.Problem.ADDRESS, config(address).problem)
        }
    }

    @Test fun aWorkingAddressIsNoProblem() {
        for (address in listOf("mac.local", "my_mac", "100.101.102.103", "[fd7a:115c:a1e0::1]", "mac.local:8790", "http://mac.local", "wss://mac.tail1234.ts.net:8443", " HTTPS://mac.tail1234.ts.net/ \n")) {
            assertNull(address, config(address).problem)
        }
    }

    @Test fun thePortCountsOnlyWhereTheAddressLeavesItOpen() {
        for (address in listOf("mac.local", "http://mac.local")) {
            assertTrue(address, config(address).usesPort)
            assertEquals(address, ChannelConfig.Problem.PORT, config(address, port = 99999).problem)
        }
        for (address in listOf("mac.local:18790", "https://mac.tail1234.ts.net", "https://mac.tail1234.ts.net:8443")) {
            assertFalse(address, config(address).usesPort)
            assertNull(address, config(address, port = 99999).problem)
        }
    }

    /** The promise behind the rule: what has no problem, OkHttp opens, whatever was typed. */
    @Test fun whateverIsTypedIsAProblemOrOpens() {
        val random = Random(54)
        val typed = listOf("mac", ".local", "100", "99999", "https", "://", ":", "/", "[", "]", "::1", "%", "?", "#", " ", "_", "é")
        repeat(20_000) {
            val c = config((0..random.nextInt(6)).joinToString("") { typed.random(random) }, port = random.nextInt(-1, 70_000))
            if (c.problem == null) assertEquals(c.address, "/ws", Request.Builder().url(c.wsUrl).build().url.encodedPath)
        }
    }
}
