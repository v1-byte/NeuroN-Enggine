package com.neuron.hf

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TreePaginationTest {
    @Test
    fun next_link_dibaca_dari_header_link() {
        val h = "<https://huggingface.co/api/models/a/b/tree/main?recursive=true&cursor=abc>; rel=\"next\""
        assertEquals("https://huggingface.co/api/models/a/b/tree/main?recursive=true&cursor=abc", nextPageUrl(h))
    }

    @Test
    fun next_dipilih_di_antara_beberapa_rel() {
        val h = "<https://huggingface.co/x?p=0>; rel=\"prev\", <https://huggingface.co/x?p=2>; rel=\"next\""
        assertEquals("https://huggingface.co/x?p=2", nextPageUrl(h))
    }

    @Test
    fun tanpa_header_atau_tanpa_next_berhenti() {
        assertNull(nextPageUrl(null))
        assertNull(nextPageUrl("<https://huggingface.co/x?p=0>; rel=\"prev\""))
    }

    @Test
    fun host_lain_ditolak_agar_token_tidak_bocor() {
        assertNull(nextPageUrl("<https://evil.example.com/steal>; rel=\"next\""))
        assertNull(nextPageUrl("<http://huggingface.co/x>; rel=\"next\""))
    }
}
