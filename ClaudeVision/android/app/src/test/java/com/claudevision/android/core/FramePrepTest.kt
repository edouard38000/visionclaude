package com.claudevision.android.core

import org.junit.Assert.assertEquals
import org.junit.Test

/** The sizes the iOS FramePrepTests check, on the pure size rule both apps share. */
class FramePrepTest {
    @Test fun landscapeFrameScalesToTheLongEdgeWithAspectKept() {
        assertEquals(FramePrep.Size(768, 432), FramePrep.targetSize(1920, 1080, 768))
    }

    @Test fun portraitGlassesFrameScalesByItsHeight() {
        assertEquals(FramePrep.Size(576, 1024), FramePrep.targetSize(720, 1280, 1024))
    }

    @Test fun smallerFrameIsNeverUpscaled() {
        assertEquals(FramePrep.Size(640, 480), FramePrep.targetSize(640, 480, 1024))
    }

    @Test fun targetSizeRoundsAndKeepsAspect() {
        assertEquals(167, FramePrep.targetSize(1000, 333, 500).height)
        assertEquals(FramePrep.Size(500, 500), FramePrep.targetSize(1000, 1000, 500))
        assertEquals(1920, FramePrep.targetSize(1920, 1080, 0).width)
    }

    @Test fun jpegQualityIsClampedToZeroToHundred() {
        assertEquals(85, FramePrep.jpegQuality(0.85))
        assertEquals(100, FramePrep.jpegQuality(3.0))
        assertEquals(0, FramePrep.jpegQuality(-1.0))
    }

    @Test fun theUsualFrameIsTheSameSizeAsOnIos() {
        assertEquals(1024, FramePrep.DEFAULT_LONG_EDGE)
    }
}
