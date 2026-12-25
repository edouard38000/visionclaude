package com.claudevision.android.ui

import com.claudevision.android.core.BrainChoice
import com.claudevision.android.core.OfferedBrain
import com.claudevision.android.net.GatewayException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the screen says when the computer goes away. */
class SessionStateTest {
    private val connected = SessionState(connection = Connection.CONNECTED, activeBrain = BrainChoice.ClaudeCode)

    // Losing the channel (#56)

    @Test fun aLostConnectionEndsThinkingAndListening() {
        for (phase in listOf(Phase.THINKING, Phase.LISTENING)) {
            val lost = connected.copy(phase = phase, partial = "what is").afterLoss(retrying = true, error = "can't reach it")
            assertEquals(connected.copy(connection = Connection.CONNECTING), lost)
        }
    }

    @Test fun aReplyIsHeardToTheEndWhileTheConnectionIsTriedAgain() {
        val lost = connected.copy(phase = Phase.SPEAKING).afterLoss(retrying = true, error = "can't reach it")
        assertEquals(Phase.SPEAKING, lost.phase)
        assertEquals(Connection.CONNECTING, lost.connection)
    }

    @Test fun afterTheLastFailedAttemptItSaysDisconnectedAndWhy() {
        val lost = connected.copy(connection = Connection.CONNECTING, phase = Phase.THINKING).afterLoss(retrying = false, error = "can't reach it")
        assertEquals(Connection.DISCONNECTED, lost.connection)
        assertEquals(Phase.IDLE, lost.phase)
        assertEquals("can't reach it", lost.error)
    }

    @Test fun aLossAfterDisconnectChangesNothing() {
        val off = SessionState()
        for (retrying in listOf(true, false)) assertEquals(off, off.afterLoss(retrying, error = "can't reach it"))
    }

    // Typing while a Reply is on its way

    @Test fun typedWordsWaitUntilTheReplyIsThere() {
        assertFalse("Send would drop them", connected.copy(phase = Phase.THINKING).canSend)
        for (phase in listOf(Phase.IDLE, Phase.LISTENING, Phase.SPEAKING)) assertTrue("$phase", connected.copy(phase = phase).canSend)
    }

    // Mute

    @Test fun theMicComesBackAfterAConnectAndAfterAReply() {
        assertTrue(connected.listensAgain)
        for (phase in Phase.entries - Phase.IDLE) assertFalse("$phase", connected.copy(phase = phase).listensAgain)
        for (connection in Connection.entries - Connection.CONNECTED) assertFalse("$connection", connected.copy(connection = connection).listensAgain)
    }

    @Test fun muteHoldsThroughAReplyAndALostConnection() {
        val muted = connected.copy(muted = true)
        val connectedAgain = muted.afterLoss(retrying = true, error = "can't reach it").copy(connection = Connection.CONNECTED)
        assertFalse("the mic is on again after a Reply", muted.listensAgain)
        assertFalse("the mic is on again after a reconnect", connectedAgain.listensAgain)
    }

    // Asking for the gateway's Brains (#57)

    @Test fun noGatewayIsOnlyAnErrorInGatewayMode() {
        val answer = Result.failure<List<OfferedBrain>>(GatewayException(404, "Not found"))
        assertNull("the channel has no /config", connected.withBrains(answer, gatewayMode = false).error)
        assertEquals("Gateway /config unreachable: Not found", connected.withBrains(answer, gatewayMode = true).error)
    }

    @Test fun theBrainsAGatewayOffersCanBePickedInEveryMode() {
        val brains = listOf(OfferedBrain("qwen", vision = true, tools = false, local = true))
        for (gatewayMode in listOf(true, false)) {
            assertEquals(connected.copy(offeredBrains = brains), connected.withBrains(Result.success(brains), gatewayMode))
        }
    }
}
