package com.claudevision.android.core

import kotlin.math.roundToInt

/**
 * Frame prep (ticket #8), the size rule shared with iOS: every Frame's long edge
 * is at most `longEdge` pixels, aspect kept, never upscaled, then JPEG at the
 * Settings quality. The bitmap work is in glasses/FrameEncoder.kt.
 */
object FramePrep {
    /** The usual Frame's long edge: iOS FramePrep.placeholderLongEdge. */
    const val DEFAULT_LONG_EDGE = 1024

    /** iOS ClaudeConfig.videoJPEGQuality. */
    const val DEFAULT_JPEG_QUALITY = 0.85

    data class Size(val width: Int, val height: Int)

    fun targetSize(width: Int, height: Int, longEdge: Int): Size {
        val long = maxOf(width, height)
        if (longEdge <= 0 || long <= longEdge) return Size(width, height)
        val scale = longEdge.toDouble() / long
        val w = if (width >= height) longEdge else maxOf(1, (width * scale).roundToInt())
        val h = if (height > width) longEdge else maxOf(1, (height * scale).roundToInt())
        return Size(w, h)
    }

    /** 0…1 quality as Android's 0…100 JPEG quality. */
    fun jpegQuality(quality: Double): Int = (quality.coerceIn(0.0, 1.0) * 100).roundToInt()
}
