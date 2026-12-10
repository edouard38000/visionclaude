package com.claudevision.android.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class ChannelMessageTest {
    private val config = ChannelConfig(address = "https://mac.tail1234.ts.net", channelToken = "t")

    @Test fun readsStatus() {
        assertEquals(ChannelMessage.Status("connected"), ChannelMessage.parse("""{"type":"status","status":"connected"}""", config))
    }

    @Test fun aReplysAudioBecomesAFullUrlWithTheToken() {
        val msg = ChannelMessage.parse("""{"type":"reply","id":"1","text":"Hi","audio_url":"/voice/42"}""", config)
        assertEquals(ChannelMessage.Reply("Hi", "https://mac.tail1234.ts.net/voice/42?token=t"), msg)
    }

    @Test fun aReplyWithoutAudioHasNone() {
        assertEquals(ChannelMessage.Reply("Hi", null), ChannelMessage.parse("""{"type":"reply","text":"Hi"}""", config))
    }

    @Test fun readsThinkingAndFrameRequests() {
        assertEquals(ChannelMessage.Thinking("hmm"), ChannelMessage.parse("""{"type":"thinking","text":"hmm"}""", config))
        assertEquals(
            ChannelMessage.Look(FrameRequest("vc1", FrameRequest.Detail.NORMAL)),
            ChannelMessage.parse("""{"type":"frame_request","id":"vc1"}""", config),
        )
    }

    @Test fun unknownOrBrokenMessagesAreIgnored() {
        assertNull(ChannelMessage.parse("""{"type":"other"}""", config))
        assertNull(ChannelMessage.parse("{", config))
    }

    @Test fun anUtteranceIsTextOnlyWithItsSource() {
        val msg = Json.parseToJsonElement(ChannelMessage.utterance("what is this?", source = "rayban", id = "android-1")).jsonObject
        assertEquals("what is this?", msg["text"]!!.jsonPrimitive.content)
        assertEquals("rayban", msg["source"]!!.jsonPrimitive.content)
        assertEquals("android-1", msg["id"]!!.jsonPrimitive.content)
        // Look: no Frame rides along with an Utterance; Claude asks for one.
        assertFalse(msg.containsKey("image"))
    }
}
