package com.claudevision.android.core

import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Test

/** Same cases as the iOS BrainRouterTests: picker and fallback order match. */
class BrainRouterTest {
    private val ollama = OfferedBrain("ollama", vision = true, tools = true, local = true)
    private val lmstudio = OfferedBrain("lmstudio", vision = true, tools = false, local = true)
    private val gemini = OfferedBrain("gemini", vision = true, tools = true, local = false)

    @Test fun defaultOrderIsChosenThenLocalModelsThenPhone() {
        val order = BrainRouter.defaultOrder(BrainChoice.ClaudeCode, listOf(gemini, ollama, lmstudio))
        assertEquals(listOf(BrainChoice.ClaudeCode, BrainChoice.Gateway("ollama"), BrainChoice.Gateway("lmstudio"), BrainChoice.Phone), order)
    }

    @Test fun defaultOrderDoesNotRepeatAChosenLocalModel() {
        val order = BrainRouter.defaultOrder(BrainChoice.Gateway("ollama"), listOf(ollama))
        assertEquals(listOf(BrainChoice.Gateway("ollama"), BrainChoice.Phone), order)
    }

    @Test fun nothingOfferedFallsStraightToPhone() {
        assertEquals(listOf(BrainChoice.ClaudeCode, BrainChoice.Phone), BrainRouter.defaultOrder(BrainChoice.ClaudeCode, emptyList()))
    }

    @Test fun nextSkipsUnreachableBrains() {
        val offered = listOf(gemini, ollama, lmstudio)
        val order = BrainRouter.defaultOrder(BrainChoice.Gateway("gemini"), offered)
        val next = BrainRouter.next(order, after = BrainChoice.Gateway("gemini"), unreachable = setOf(BrainChoice.Gateway("ollama")), offered = offered)
        assertEquals(BrainChoice.Gateway("lmstudio"), next)
    }

    @Test fun nextSkipsBrainsTheGatewayNoLongerOffers() {
        val order = listOf(BrainChoice.Gateway("gemini"), BrainChoice.Gateway("ollama"), BrainChoice.Phone)
        assertEquals(BrainChoice.Phone, BrainRouter.next(order, after = BrainChoice.Gateway("gemini"), unreachable = emptySet(), offered = listOf(gemini)))
    }

    @Test fun fromTheStartTheChosenBrainAnswersFirst() {
        val order = BrainRouter.defaultOrder(BrainChoice.Gateway("gemini"), listOf(gemini, ollama))
        assertEquals(BrainChoice.Gateway("gemini"), BrainRouter.next(order, after = null, unreachable = emptySet(), offered = listOf(gemini, ollama)))
    }

    @Test fun phoneIsTheLastResort() {
        val order = listOf(BrainChoice.ClaudeCode, BrainChoice.Phone)
        assertEquals(BrainChoice.Phone, BrainRouter.next(order, after = BrainChoice.Phone, unreachable = setOf(BrainChoice.ClaudeCode), offered = emptyList()))
    }

    @Test fun savedOrderKeepsTheUsersOrderWithChosenFirstAndPhoneLast() {
        val saved = listOf(BrainChoice.Phone, BrainChoice.Gateway("lmstudio"), BrainChoice.Gateway("ollama"), BrainChoice.ClaudeCode)
        val order = BrainRouter.order(BrainChoice.Gateway("gemini"), saved, listOf(gemini, ollama, lmstudio))
        assertEquals(listOf(BrainChoice.Gateway("gemini"), BrainChoice.Gateway("lmstudio"), BrainChoice.Gateway("ollama"), BrainChoice.ClaudeCode, BrainChoice.Phone), order)
    }

    @Test fun savedOrderGainsANewlyOfferedLocalModel() {
        val order = BrainRouter.order(BrainChoice.ClaudeCode, listOf(BrainChoice.ClaudeCode, BrainChoice.Phone), listOf(ollama))
        assertEquals(listOf(BrainChoice.ClaudeCode, BrainChoice.Gateway("ollama"), BrainChoice.Phone), order)
    }

    @Test fun choicesSurviveASaveAndLoad() {
        val order = listOf(BrainChoice.ClaudeCode, BrainChoice.Gateway("ollama"), BrainChoice.Phone)
        val json = Json.encodeToString(ListSerializer(BrainChoice.serializer()), order)
        assertEquals(order, Json.decodeFromString(ListSerializer(BrainChoice.serializer()), json))
    }

    @Test fun labelsMatchIos() {
        assertEquals("Claude Code", BrainChoice.ClaudeCode.label)
        assertEquals("Claude API", BrainChoice.Gateway("anthropic").label)
        assertEquals("LM Studio", BrainChoice.Gateway("lmstudio").label)
        assertEquals("Phone only", BrainChoice.Phone.label)
    }

    @Test fun onlyNetworkAndServerErrorsFallBack() {
        assertEquals(true, BrainRouter.shouldFallBack(statusCode = null))
        assertEquals(true, BrainRouter.shouldFallBack(statusCode = 0))
        assertEquals(true, BrainRouter.shouldFallBack(statusCode = 502))
        assertEquals(false, BrainRouter.shouldFallBack(statusCode = 400))
    }
}
