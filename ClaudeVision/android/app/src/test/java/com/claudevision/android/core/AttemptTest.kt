package com.claudevision.android.core

import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.IOException

/** Disconnect cancels the session's work. What comes next in it would turn the camera or the mic on again. */
class AttemptTest {
    @Test fun aFailureIsAResult() = runTest {
        assertEquals("a picture", attempt { "a picture" }.getOrNull())
        assertEquals("no camera", attempt { throw IOException("no camera") }.exceptionOrNull()?.message)
    }

    @Test fun aCancelledPictureIsNotTriedAgain() = runTest {
        assertFalse("the camera is on again", goesOnAfterACancel { awaitCancellation() })
    }

    /** A request that is under way ends with an error of its own. */
    @Test fun aCancelledQuestionIsNotAskedAgain() = runTest {
        assertFalse("the next Brain is asked", goesOnAfterACancel { try { awaitCancellation() } finally { throw IOException("timeout") } })
    }

    private fun TestScope.goesOnAfterACancel(step: suspend () -> Unit): Boolean {
        var wentOn = false
        val work = launch {
            attempt { step() }
            wentOn = true
        }
        runCurrent()
        work.cancel()
        runCurrent()
        return wentOn
    }
}
