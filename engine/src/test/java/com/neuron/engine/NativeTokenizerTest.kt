package com.neuron.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeTokenizerTest {
    @Test
    fun potongan_utf8_utuh_didekode_menjadi_teks() {
        val t = NativeTokenizer.decode(7, " halo".toByteArray())
        assertEquals(" halo", t.text)
        assertFalse(t.partial)
        assertEquals(7, t.id)
    }

    @Test
    fun emoji_utuh_tetap_teks() {
        val t = NativeTokenizer.decode(1, "😀".toByteArray())
        assertEquals("😀", t.text)
        assertFalse(t.partial)
    }

    @Test
    fun potongan_utf8_parsial_ditandai_dan_diberi_hex() {
        val emoji = "😀".toByteArray()   // F0 9F 98 80
        val t = NativeTokenizer.decode(9, emoji.copyOfRange(0, 2))
        assertTrue(t.partial)
        assertEquals("", t.text)
        assertEquals("\\xF0\\x9F", t.hex)
    }

    @Test
    fun build_memakai_total_dari_elemen_terakhir_dan_menandai_terpotong() {
        // kapasitas 3 + 1 slot total; teks sebenarnya 10 token, hanya 3 yang dikembalikan
        val ids = intArrayOf(5, 6, 7, 10)
        val pieces = arrayOf("a".toByteArray(), "b".toByteArray(), "c".toByteArray())
        val r = NativeTokenizer.build(ids, pieces, textChars = 10, textBytes = 10)
        assertEquals(10, r.total)
        assertEquals(3, r.tokens.size)
        assertTrue(r.truncated)
        assertEquals(listOf(5, 6, 7), r.tokens.map { it.id })
    }

    @Test
    fun build_tanpa_pemotongan_tidak_ditandai_terpotong() {
        val r = NativeTokenizer.build(intArrayOf(1, 2, 0, 2), arrayOf("x".toByteArray(), "y".toByteArray()), 2, 2)
        assertEquals(2, r.total)
        assertFalse(r.truncated)
    }

    @Test
    fun teks_kosong_menghasilkan_nol_token() {
        val r = NativeTokenizer.build(IntArray(5), emptyArray(), 0, 0)
        assertEquals(0, r.total)
        assertTrue(r.tokens.isEmpty())
    }
}
