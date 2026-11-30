package com.neuron.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.time.LocalDateTime

class JinjaTemplateTest {
    private fun r(t: String, vars: Map<String, Any?> = emptyMap()) = JinjaTemplate.parse(t).render(vars)
    private fun fails(t: String, vars: Map<String, Any?> = emptyMap()): String =
        try { r(t, vars); fail("Seharusnya JinjaException"); "" } catch (e: JinjaException) { e.message ?: "" }

    @Test fun looksLikeJinjaMembedakanNamaTemplateBawaan() {
        assertTrue(JinjaTemplate.looksLikeJinja("{% for m in messages %}{{ m.content }}{% endfor %}"))
        assertTrue(JinjaTemplate.looksLikeJinja("{{ bos_token }}"))
        assertFalse(JinjaTemplate.looksLikeJinja("chatml"))
        assertFalse(JinjaTemplate.looksLikeJinja(""))
    }

    @Test fun strftimeNowMemakaiJamYangBisaDiganti() {
        val old = JinjaTemplate.clock
        try {
            JinjaTemplate.clock = { LocalDateTime.of(2026, 3, 7, 14, 5, 9) }
            assertEquals("07 March 2026 14:05:09 PM Sat", r("{{ strftime_now('%d %B %Y %H:%M:%S %p %a') }}"))
        } finally { JinjaTemplate.clock = old }
    }

    @Test fun raiseExceptionMembawaPesanTemplate() {
        assertEquals("peran salah", fails("{{ raise_exception('peran salah') }}"))
    }

    @Test fun variabelTakTerdefinisiDiAtributMelempar() {
        assertTrue(fails("{{ foo.bar }}").contains("bar"))
        assertEquals("x", r("{{ foo is defined and 'y' or 'x' }}"))
    }

    @Test fun perulanganTakBerujungDihentikanBatasLangkah() {
        val m = fails("{% macro f(n) %}{{ f(n + 1) }}{% endmacro %}{{ f(0) }}")
        assertTrue(m.contains("bersarang"))
        // range dibatasi 100.000, tetapi loop bersarang bisa melewati batas langkah
        val big = fails("{% for a in range(90000) %}{% for b in range(90000) %}x{% endfor %}{% endfor %}")
        assertTrue(big.contains("berat") || big.contains("besar"))
    }

    @Test fun keluaranRaksasaDitolak() {
        val m = fails("{% for i in range(5000) %}{{ 'x' * 100000 }}{% endfor %}")
        assertTrue(m.contains("berat") || m.contains("besar"))
    }

    @Test fun pernyataanTakDidukungDitolakDenganPesanJelas() {
        assertTrue(fails("{% include 'x' %}").contains("include"))
        assertTrue(fails("{% extends 'x' %}").contains("extends"))
    }

    @Test fun sintaksSalahMelemparBukanCrash() {
        fails("{{ 1 + }}")
        fails("{% if x %}")
        fails("{{ x")
        fails("{% endif %}")
        fails("{{ 'abc }}")
        fails("{% for in x %}{% endfor %}")
    }

    @Test fun tojsonMendukungIndentDanEscape() {
        val m = mapOf("a" to 1L, "b" to listOf(1L, 2L), "c" to "é\"x")
        assertEquals("{\"a\": 1, \"b\": [1, 2], \"c\": \"é\\\"x\"}", JinjaTemplate.toJson(m))
        assertEquals("{\n  \"a\": 1\n}", JinjaTemplate.toJson(mapOf("a" to 1L), 2))
    }

    @Test fun nilaiKotlinInt_Double_dipakaiSebagaiAngka() {
        assertEquals("3 2.5 True", r("{{ a + 1 }} {{ b }} {{ c }}", mapOf("a" to 2, "b" to 2.5, "c" to true)))
    }
}
