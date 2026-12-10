package com.claudevision.android.net

import com.claudevision.android.core.ChannelConfig
import com.claudevision.android.core.ChannelMessage
import com.claudevision.android.core.FrameRequest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * The channel's WebSocket as the channel server speaks it (routes/socket.ts): the
 * token on the upgrade, `status`, `reply` and `frame_request` in, Utterances and
 * `frame` answers out. A MockWebServer plays the computer side.
 */
class ChannelClientTest {
    private val server = MockWebServer()
    private val fromPhone = LinkedBlockingQueue<String>()
    private var serverSocket: WebSocket? = null
    private lateinit var client: ChannelClient
    private val received = LinkedBlockingQueue<ChannelMessage>()

    @Before fun setUp() {
        server.enqueue(MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                serverSocket = webSocket
                webSocket.send("""{"type":"status","status":"connected"}""")
            }
            override fun onMessage(webSocket: WebSocket, text: String) {
                fromPhone.add(text)
            }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(1000, null)
            }
        }))
        server.start()
        val config = ChannelConfig(address = server.hostName, port = server.port, channelToken = "secret")
        client = ChannelClient(config) { received.add(it) }
    }

    @After fun tearDown() {
        client.disconnect()
        server.shutdown()
    }

    private fun next(): ChannelMessage = received.poll(5, TimeUnit.SECONDS) ?: error("no message from the channel")

    @Test fun connectsWithTheTokenAndReportsConnected() {
        client.connect()
        assertEquals(ChannelMessage.Status("connected"), next())
        val upgrade = server.takeRequest(5, TimeUnit.SECONDS)!!
        assertEquals("/ws?token=secret", upgrade.path)
        assertEquals("Bearer secret", upgrade.getHeader("Authorization"))
        assertTrue(client.isConnected.value)
    }

    @Test fun aLookIsAnsweredWithAFrame() {
        client.connect()
        next()
        serverSocket!!.send("""{"type":"frame_request","id":"vc1-1","detail":"high"}""")
        val look = next() as ChannelMessage.Look
        assertEquals(FrameRequest("vc1-1", FrameRequest.Detail.HIGH), look.request)

        client.sendFrame(look.request, jpeg = byteArrayOf(9, 9), source = "iphone", sent = FrameRequest.Detail.NORMAL)
        val answer = Json.parseToJsonElement(fromPhone.poll(5, TimeUnit.SECONDS)!!).jsonObject
        assertEquals("frame", answer["type"]!!.jsonPrimitive.content)
        assertEquals("vc1-1", answer["request_id"]!!.jsonPrimitive.content)
        assertEquals("normal", answer["detail"]!!.jsonPrimitive.content)
        assertEquals("CQk=", answer["image"]!!.jsonPrimitive.content)
    }

    @Test fun aLookWithNoFrameSaysSo() {
        client.connect()
        next()
        client.sendFrame(FrameRequest("vc2", FrameRequest.Detail.NORMAL), jpeg = null, source = "iphone")
        val answer = Json.parseToJsonElement(fromPhone.poll(5, TimeUnit.SECONDS)!!).jsonObject
        assertEquals(JsonNull, answer["image"])
    }

    @Test fun anUtteranceGoesOutAndTheReplyComesBackWithItsVoice() {
        client.connect()
        next()
        client.sendUtterance("what am I holding?", source = "rayban")
        val sent = Json.parseToJsonElement(fromPhone.poll(5, TimeUnit.SECONDS)!!).jsonObject
        assertEquals("what am I holding?", sent["text"]!!.jsonPrimitive.content)
        assertEquals("rayban", sent["source"]!!.jsonPrimitive.content)

        serverSocket!!.send("""{"type":"reply","id":"1","text":"A mug.","audio_url":"/voice/abc"}""")
        val reply = next() as ChannelMessage.Reply
        assertEquals("A mug.", reply.text)
        assertEquals("http://${server.hostName}:${server.port}/voice/abc?token=secret", reply.audioUrl)
    }
}
