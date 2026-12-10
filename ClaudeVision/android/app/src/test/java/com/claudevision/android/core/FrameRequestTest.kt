package com.claudevision.android.core

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.util.Base64

class FrameRequestTest {
    @Test fun readsAFrameRequest() {
        val req = FrameRequest.parse("""{"type":"frame_request","id":"vc1-1","detail":"high"}""")
        assertEquals("vc1-1", req?.id)
        assertEquals(FrameRequest.Detail.HIGH, req?.detail)
    }

    @Test fun missingOrUnknownDetailIsNormal() {
        assertEquals(FrameRequest.Detail.NORMAL, FrameRequest.parse("""{"type":"frame_request","id":"a"}""")?.detail)
        assertEquals(FrameRequest.Detail.NORMAL, FrameRequest.parse("""{"type":"frame_request","id":"a","detail":"ultra"}""")?.detail)
    }

    @Test fun otherMessagesAreNotFrameRequests() {
        assertNull(FrameRequest.parse("""{"type":"reply","id":"a","text":"hi"}"""))
        assertNull(FrameRequest.parse("""{"type":"frame_request"}"""))
        assertNull(FrameRequest.parse("""{"type":"frame_request","id":""}"""))
        assertNull(FrameRequest.parse("not json"))
    }

    @Test fun highDetailAsksForALargerFrame() {
        val normal = FrameRequest("a", FrameRequest.Detail.NORMAL)
        val high = FrameRequest("a", FrameRequest.Detail.HIGH)
        assertEquals(1024, normal.longEdge(normal = 1024))
        assertEquals(FrameRequest.HIGH_DETAIL_LONG_EDGE, high.longEdge(normal = 1024))
        assertEquals(4000, high.longEdge(normal = 4000))
    }

    @Test fun answerCarriesTheRequestIdAndTheImage() {
        val msg = FrameRequest("vc9-3", FrameRequest.Detail.HIGH)
            .answer(byteArrayOf(1, 2, 3), source = "rayban").jsonObject
        assertEquals("frame", msg["type"]!!.jsonPrimitive.content)
        assertEquals("vc9-3", msg["request_id"]!!.jsonPrimitive.content)
        assertEquals("high", msg["detail"]!!.jsonPrimitive.content)
        assertEquals("rayban", msg["source"]!!.jsonPrimitive.content)
        assertEquals(Base64.getEncoder().encodeToString(byteArrayOf(1, 2, 3)), msg["image"]!!.jsonPrimitive.content)
    }

    @Test fun aHighRequestAnsweredWithTheUsualFrameSaysNormal() {
        val msg = FrameRequest("a", FrameRequest.Detail.HIGH)
            .answer(byteArrayOf(1), source = "iphone", sent = FrameRequest.Detail.NORMAL).jsonObject
        assertEquals("normal", msg["detail"]!!.jsonPrimitive.content)
    }

    @Test fun noFrameAnswerHasANullImage() {
        val msg = FrameRequest("vc2-1", FrameRequest.Detail.NORMAL).noFrameAnswer().jsonObject
        assertEquals("frame", msg["type"]!!.jsonPrimitive.content)
        assertEquals("vc2-1", msg["request_id"]!!.jsonPrimitive.content)
        assertEquals(JsonNull, msg["image"])
    }
}
