package com.neuron.engine

import com.neuron.model.ChatParams
import com.neuron.model.ChatResponseMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatResponsePromptTest {
    @Test fun privateModeAddsPrivacyGuidanceAndKeepsCustomPrompt() {
        val result = ChatResponsePrompt.apply(ChatParams(systemPrompt = "Jawab dalam bahasa Indonesia."), ChatResponseMode.PRIVATE)

        assertTrue(result.systemPrompt.startsWith("Jawab dalam bahasa Indonesia."))
        assertTrue(result.systemPrompt.contains("Mode balasan privat"))
        assertTrue(result.systemPrompt.contains("jangan tampilkan kembali"))
    }

    @Test fun openModeEncouragesBroadAnswersButDoesNotClaimUnrestrictedBehavior() {
        val result = ChatResponsePrompt.apply(ChatParams(systemPrompt = "Base."), ChatResponseMode.OPEN)

        assertTrue(result.systemPrompt.contains("Mode balasan terbuka"))
        assertTrue(result.systemPrompt.contains("guardrail aplikasi"))
        assertTrue(result.systemPrompt.contains("bukan jaminan"))
    }

    @Test fun modeDoesNotMutateOriginalParameters() {
        val original = ChatParams(systemPrompt = "Base.")

        val result = ChatResponsePrompt.apply(original, ChatResponseMode.OPEN)

        assertEquals("Base.", original.systemPrompt)
        assertTrue(result.systemPrompt.startsWith(original.systemPrompt))
    }

    @Test fun bothModesAddAccuracyGuidance() {
        for (mode in ChatResponseMode.values()) {
            val result = ChatResponsePrompt.apply(ChatParams(systemPrompt = "Base."), mode)
            assertTrue(result.systemPrompt.contains("jangan mengarang"))
        }
    }

    @Test fun personaReplacesSystemPromptAndOverridesTemperature() {
        val base = ChatParams(systemPrompt = "Base.", temperature = 0.8f)
        val r = ChatResponsePrompt.withPersona(base, ChatPersona("Kamu tutor matematika.", 0.3f))
        assertEquals("Kamu tutor matematika.", r.systemPrompt)
        assertEquals(0.3f, r.temperature, 0.0001f)
        assertEquals("Base.", base.systemPrompt)   // asli tidak dimutasi
    }

    @Test fun emptyOrNullPersonaChangesNothing() {
        val base = ChatParams(systemPrompt = "Base.", temperature = 0.8f)
        assertEquals(base, ChatResponsePrompt.withPersona(base, null))
        assertEquals(base, ChatResponsePrompt.withPersona(base, ChatPersona("   ", null)))
    }

    @Test fun personaWithOnlyTemperatureKeepsProjectPrompt() {
        val r = ChatResponsePrompt.withPersona(ChatParams(systemPrompt = "Base."), ChatPersona("", 5f))
        assertEquals("Base.", r.systemPrompt)
        assertEquals(2f, r.temperature, 0.0001f)   // dibatasi 0..2
    }

    @Test fun personaPromptIsTrimmedToLimitAndStillGetsAccuracyGuidance() {
        val r = ChatResponsePrompt.withPersona(ChatParams(), ChatPersona("x".repeat(5000)))
        assertEquals(ChatResponsePrompt.MAX_PERSONA_CHARS, r.systemPrompt.length)
        val full = ChatResponsePrompt.apply(r, ChatResponseMode.PRIVATE)
        assertTrue(full.systemPrompt.contains("jangan mengarang"))
    }
}
