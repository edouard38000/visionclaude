package com.claudevision.android.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** One Brain the app can talk to (iOS BrainChoice, spec #25). */
@Serializable
sealed class BrainChoice {
    /** The Claude Code session over the channel. The default. */
    @Serializable @SerialName("claudeCode")
    data object ClaudeCode : BrainChoice()

    /** A Brain the gateway offers (its /config `brains`), by name. */
    @Serializable @SerialName("gateway")
    data class Gateway(val name: String) : BrainChoice()

    /** Phone-only: no computer side. The last resort. */
    @Serializable @SerialName("phone")
    data object Phone : BrainChoice()

    val label: String
        get() = when (this) {
            ClaudeCode -> "Claude Code"
            is Gateway -> displayName(name)
            Phone -> "Phone only"
        }

    companion object {
        fun displayName(name: String): String = when (name) {
            "anthropic" -> "Claude API"
            "openai" -> "OpenAI"
            "gemini" -> "Gemini"
            "ollama" -> "Ollama"
            "lmstudio" -> "LM Studio"
            "openai-compatible" -> "OpenAI-compatible"
            else -> name
        }
    }
}

/** A Brain the gateway offers, as /config lists it. */
@Serializable
data class OfferedBrain(val name: String, val vision: Boolean, val tools: Boolean, val local: Boolean)

/** Brain picker and automatic fallback (#30), the same rules as iOS BrainRouter. */
object BrainRouter {
    /** Chosen Brain, then each local model the computer offers, then phone-only. */
    fun defaultOrder(chosen: BrainChoice, offered: List<OfferedBrain>): List<BrainChoice> =
        (listOf(chosen) + offered.filter { it.local }.map { BrainChoice.Gateway(it.name) } + BrainChoice.Phone).distinct()

    /** The user's own order with the chosen Brain first, newly offered ones after, phone-only last. */
    fun order(chosen: BrainChoice, saved: List<BrainChoice>?, offered: List<OfferedBrain>): List<BrainChoice> {
        if (saved.isNullOrEmpty()) return defaultOrder(chosen, offered)
        val order = listOf(chosen) + saved.filter { it != BrainChoice.Phone } + defaultOrder(chosen, offered)
        return order.filter { it != BrainChoice.Phone }.distinct() + BrainChoice.Phone
    }

    /** The first Brain after [after] that can answer; phone-only when nothing else is left. */
    fun next(
        order: List<BrainChoice>,
        after: BrainChoice?,
        unreachable: Set<BrainChoice>,
        offered: List<OfferedBrain>,
    ): BrainChoice {
        val names = offered.map { it.name }.toSet()
        val start = after?.let { order.indexOf(it) }?.takeIf { it >= 0 }?.plus(1) ?: 0
        for (choice in order.drop(start)) {
            if (choice in unreachable) continue
            if (choice is BrainChoice.Gateway && choice.name !in names) continue
            return choice
        }
        return BrainChoice.Phone
    }

    /** A network error (no status) or a 5xx moves on to the next Brain; a 4xx does not. */
    fun shouldFallBack(statusCode: Int?): Boolean = statusCode == null || statusCode == 0 || statusCode >= 500
}
