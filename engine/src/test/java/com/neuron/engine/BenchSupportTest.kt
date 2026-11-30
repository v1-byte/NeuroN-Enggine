package com.neuron.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BenchSupportTest {
    private val gb = 1024L * 1024 * 1024

    @Test
    fun sample_speeds_are_tokens_per_second() {
        val s = BenchSample(ppMs = 2000.0, tgMs = 4000.0, ppTokens = 512, tgTokens = 128)
        assertEquals(256.0, s.ppTps, 1e-9)
        assertEquals(32.0, s.tgTps, 1e-9)
        assertEquals(0.0, BenchSample(0.0, 0.0, 10, 10).ppTps, 0.0)
    }

    @Test
    fun genstats_prefill_speed_ignores_cached_tokens() {
        val s = GenStats(promptTokens = 600, completionTokens = 50, millis = 3000, reusedTokens = 100, prefillMillis = 1000, firstTokenMillis = 1100)
        assertEquals(500.0, s.prefillTokensPerSecond, 1e-9)   // (600-100) token dalam 1 detik
        assertEquals(0.0, GenStats(promptTokens = 10, reusedTokens = 10, prefillMillis = 5).prefillTokensPerSecond, 0.0)
        assertEquals(0.0, GenStats().prefillTokensPerSecond, 0.0)   // konstruktor lama tetap valid
    }

    @Test
    fun kv_bytes_matches_formula_and_quantized_is_smaller() {
        // 2 * 24 layer * 4096 ctx * 128 dim * 2 byte = 50_331_648
        assertEquals(50_331_648L, FitEstimator.kvBytes(24, 4096, 128, "f16"))
        assertTrue(FitEstimator.kvBytes(24, 4096, 128, "q8_0") < FitEstimator.kvBytes(24, 4096, 128, "f16"))
        assertTrue(FitEstimator.kvBytes(24, 4096, 128, "q4_0") < FitEstimator.kvBytes(24, 4096, 128, "q8_0"))
        assertEquals(0L, FitEstimator.kvBytes(0, 4096, 128, "f16"))
    }

    @Test
    fun fit_verdict_thresholds() {
        assertEquals(FitVerdict.COMFORTABLE, FitEstimator.estimate(1 * gb, 0, 6 * gb).verdict)
        assertEquals(FitVerdict.TIGHT, FitEstimator.estimate(4 * gb, 0, 5 * gb).verdict)    // ~4.3 GB dari 5 GB
        assertEquals(FitVerdict.WONT_FIT, FitEstimator.estimate(5 * gb, 0, 5 * gb).verdict)
        assertEquals(FitVerdict.WONT_FIT, FitEstimator.estimate(1 * gb, 0, 0).verdict)
        val e = FitEstimator.estimate(2 * gb, gb / 2, 8 * gb)
        assertEquals(2 * gb + gb / 2 + FitEstimator.OVERHEAD_BYTES, e.needBytes)
    }

    @Test
    fun thread_candidates_are_sorted_unique_and_within_cores() {
        assertEquals(listOf(1), ThreadSweep.candidates(1))
        assertEquals(listOf(1, 2), ThreadSweep.candidates(2))
        val c8 = ThreadSweep.candidates(8)
        assertEquals(c8.sorted().distinct(), c8)
        assertTrue(c8.all { it in 1..8 } && 8 in c8 && 7 in c8)
        assertTrue(ThreadSweep.candidates(64).all { it <= 32 })
    }
}
