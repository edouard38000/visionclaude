package com.claudevision.android.core

import kotlinx.serialization.Serializable

/** Everything Settings holds, saved as JSON (iOS ClaudeConfig + the glasses choice). */
@Serializable
data class AppSettings(
    val address: String = "",
    val port: Int = ChannelConfig.DEFAULT_PORT,
    val channelToken: String = "",
    /** The Brain picked in Settings; Claude Code over the channel by default. */
    val brain: BrainChoice = BrainChoice.ClaudeCode,
    /** The fallback order edited in Settings; null is BrainRouter's default order. */
    val brainOrder: List<BrainChoice>? = null,
    /** Long edge of the usual Frame, in pixels (Frame prep). */
    val frameLongEdge: Int = FramePrep.DEFAULT_LONG_EDGE,
    val jpegQuality: Double = FramePrep.DEFAULT_JPEG_QUALITY,
    /** The pause that ends an Utterance (iOS speechPauseThreshold). */
    val speechPauseSeconds: Double = 1.5,
    /** "phone" or "meta". */
    val glasses: String = GLASSES_PHONE,
) {
    val channel: ChannelConfig get() = ChannelConfig(address, port, channelToken)

    /** Ready to connect: an Address, and for Claude Code a Channel Token. */
    val isComplete: Boolean
        get() = address.isNotBlank() && (brain != BrainChoice.ClaudeCode || channelToken.isNotBlank())

    companion object {
        const val GLASSES_PHONE = "phone"
        const val GLASSES_META = "meta"
    }
}
