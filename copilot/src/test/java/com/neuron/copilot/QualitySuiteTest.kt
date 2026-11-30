package com.neuron.copilot

import com.neuron.model.EvalCase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class QualitySuiteTest {
    @Test
    fun every_case_is_well_formed_and_has_a_category() {
        assertTrue(QualitySuite.cases.size >= 10)
        for (c in QualitySuite.cases) {
            assertTrue("prompt kosong: ${c.name}", c.prompt.isNotBlank())
            assertTrue("tanpa penilaian: ${c.name}", c.mustContain.isNotEmpty())
            assertTrue("tanpa kategori: ${c.name}", c.name.contains(':'))
        }
        assertEquals(QualitySuite.cases.size, QualitySuite.cases.map { it.name }.toSet().size)
    }

    @Test
    fun scoring_uses_keywords_case_insensitively() {
        val c = QualitySuite.cases.first { it.name.startsWith("Matematika: 17") }
        assertTrue(EvalRunner.score(c.name, c, "Hasilnya adalah 391.").passed)
        assertTrue(!EvalRunner.score(c.name, c, "Hasilnya 381").passed)
        val planet = QualitySuite.cases.first { it.name.contains("planet") }
        assertTrue(!EvalRunner.score(planet.name, planet, "Merkurius atau Venus").passed)   // kata terlarang
    }

    @Test
    fun category_summary_counts_pass_and_total() {
        val r = listOf(
            EvalResult("Matematika: a", "", true, emptyList(), emptyList()),
            EvalResult("Matematika: b", "", false, emptyList(), emptyList()),
            EvalResult("Kode: c", "", true, emptyList(), emptyList()),
        )
        val m = QualitySuite.byCategory(r)
        assertEquals(1 to 2, m["Matematika"])
        assertEquals(1 to 1, m["Kode"])
        assertEquals(listOf("Matematika", "Kode"), m.keys.toList())
        assertEquals("Lainnya", QualitySuite.category(""))
    }
}
