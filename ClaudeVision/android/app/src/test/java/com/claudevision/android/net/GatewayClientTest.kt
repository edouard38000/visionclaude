package com.claudevision.android.net

import com.claudevision.android.core.BrainRouter
import com.claudevision.android.core.ChannelConfig
import com.claudevision.android.core.OfferedBrain
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/** The gateway's REST routes the Brain picker uses (#30): /config and /chat. */
class GatewayClientTest {
    private val server = MockWebServer()
    private lateinit var client: GatewayClient

    @Before fun setUp() {
        server.start()
        client = GatewayClient(ChannelConfig(address = server.hostName, port = server.port, channelToken = ""))
    }

    @After fun tearDown() = server.shutdown()

    @Test fun readsTheOfferedBrains() = runTest {
        server.enqueue(MockResponse().setBody("""{"brain":"anthropic","brains":[{"name":"ollama","vision":true,"tools":false,"local":true}]}"""))
        val config = client.fetchConfig()
        assertEquals("anthropic", config.brain)
        assertEquals(listOf(OfferedBrain("ollama", vision = true, tools = false, local = true)), config.brains)
        assertEquals("/config", server.takeRequest().path)
    }

    @Test fun switchesTheBrain() = runTest {
        server.enqueue(MockResponse().setBody("{}"))
        client.useBrain("ollama")
        val req = server.takeRequest()
        assertEquals("POST", req.method)
        assertEquals("""{"brain":"ollama"}""", req.body.readUtf8())
    }

    @Test fun chatSendsTextAndFramesAndKeepsTheConversation() = runTest {
        server.enqueue(MockResponse().setBody("""{"text":"Hi","tool_calls":[],"conversation_id":"c1","brain":"ollama"}"""))
        server.enqueue(MockResponse().setBody("""{"text":"Again","tool_calls":[],"conversation_id":"c1"}"""))
        val first = client.chat("hello", listOf(byteArrayOf(1)))
        assertEquals("Hi", first.text)
        assertEquals("ollama", first.brain)
        val body = Json.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject
        assertEquals("hello", body["text"]!!.jsonPrimitive.content)
        assertEquals("AQ==", body["images"]!!.jsonArray[0].jsonPrimitive.content)

        client.chat("more", emptyList())
        val second = Json.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject
        assertEquals("c1", second["conversation_id"]!!.jsonPrimitive.content)
    }

    @Test fun aServerErrorCarriesItsStatus() = runTest {
        server.enqueue(MockResponse().setResponseCode(502).setBody("down"))
        try {
            client.chat("hello", emptyList())
            fail("expected an error")
        } catch (e: GatewayException) {
            assertEquals(502, e.statusCode)
        }
    }

    /** A Wi-Fi sign-in page and any other server at this Address answer 200 too. */
    @Test fun anAnswerThatIsNotTheGatewaysIsAnErrorToShow() = runTest {
        val page = "<html>Sign in to this Wi-Fi</html>"
        assertUnreadable(page) { client.chat("hello", emptyList()) }
        assertUnreadable("""{"ok":true}""") { client.chat("hello", emptyList()) }
        assertUnreadable(page) { client.fetchConfig() }
    }

    private suspend fun assertUnreadable(answer: String, ask: suspend () -> Unit) {
        server.enqueue(MockResponse().setBody(answer))
        try {
            ask()
            fail("expected an error")
        } catch (e: GatewayException) {
            assertEquals(200, e.statusCode)
            assertFalse("every Brain is behind this Address: no other one is tried", BrainRouter.shouldFallBack(e.statusCode))
        }
    }
}
