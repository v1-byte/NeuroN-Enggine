package com.neuron.engine

import com.neuron.model.ChatParams
import com.neuron.model.Gbnf
import com.neuron.model.validate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GbnfTest {
    @Test fun builtinJsonGrammarIsValid() {
        assertNull(Gbnf.validate(Gbnf.JSON))
    }

    @Test fun resolvePrefersCustomGrammarThenJsonMode() {
        assertEquals("", Gbnf.resolve(ChatParams()))
        assertEquals(Gbnf.JSON, Gbnf.resolve(ChatParams(jsonMode = true)))
        assertEquals("root ::= \"a\"", Gbnf.resolve(ChatParams(jsonMode = true, grammar = "root ::= \"a\"")))
    }

    @Test fun validateAcceptsCommentsAndMultilineRules() {
        assertNull(Gbnf.validate("# komentar\nroot ::= \"a\" # ekor\n"))
        assertNull(Gbnf.validate("root ::= (\n  \"a\" |\n  b\n)\nb ::= [x-z]+\n"))
        assertNull(Gbnf.validate(""))   // kosong = tanpa grammar
    }

    @Test fun validateRejectsCommonMistakes() {
        assertTrue(Gbnf.validate("x ::= \"a\"")!!.contains("root"))
        assertTrue(Gbnf.validate("root ::= foo")!!.contains("foo"))
        assertTrue(Gbnf.validate("root ::= \"a")!!.contains("kutip"))
        assertTrue(Gbnf.validate("root ::= (\"a\"")!!.contains("("))
        assertTrue(Gbnf.validate("root ::= [a-z")!!.contains("["))
        assertTrue(Gbnf.validate("root ::= a\na ::= \"x\"\na ::= \"y\"")!!.contains("dua kali"))
        assertTrue(Gbnf.validate("root ::=")!!.contains("kosong"))
    }

    @Test fun litEscapesQuotesBackslashesAndNewlines() {
        assertEquals("\"a\\\"b\\\\c\\n\"", Gbnf.lit("a\"b\\c\n"))
    }

    @Test fun schemaGrammarForObjectWithRequiredAndOptional() {
        val g = Gbnf.schemaGrammar("""{"type":"object","properties":{"city":{"type":"string"},"days":{"type":"integer"}},"required":["city"]}""")
        assertNull(g, Gbnf.validate(g))
        assertTrue(g, g.startsWith("root ::= "))
        assertTrue(g, g.contains("\"\\\"city\\\"\""))          // kunci wajib
        assertTrue(g, g.contains("(\",\" ws \"\\\"days\\\"\""))  // kunci opsional didahului koma dan bertanda ?
    }

    @Test fun schemaGrammarForEnumArrayAndAnyOf() {
        val g = Gbnf.schemaGrammar("""{"type":"object","properties":{"unit":{"enum":["c","f"]},"xs":{"type":"array","items":{"type":"number"},"minItems":1},"v":{"anyOf":[{"type":"string"},{"type":"null"}]}},"required":["unit","xs","v"]}""")
        assertNull(g, Gbnf.validate(g))
        assertTrue(g, g.contains("\"\\\"c\\\"\" | \"\\\"f\\\"\""))
    }

    @Test fun schemaWithoutPropertiesFallsBackToFreeJsonObject() {
        val g = Gbnf.schemaGrammar("""{"type":"object","properties":{}}""")
        assertNull(g, Gbnf.validate(g))
        assertTrue(g, g.contains("value ::="))
    }

    @Test fun schemaAllOptionalPropertiesStaysValid() {
        val g = Gbnf.schemaGrammar("""{"type":"object","properties":{"a":{"type":"string"},"b":{"type":"boolean"},"c":{"type":"null"}}}""")
        assertNull(g, Gbnf.validate(g))
    }

    @Test fun chatParamsValidationCoversNewSamplerFields() {
        fun bad(p: ChatParams): String = try { p.validate(); "" } catch (e: IllegalArgumentException) { e.message.orEmpty() }
        assertEquals("", bad(ChatParams()))
        assertEquals("", bad(ChatParams(mirostat = 2, mirostatTau = 5f, mirostatEta = 0.1f, typicalP = 0.9f, penaltyLastN = -1, jsonMode = true)))
        assertTrue(bad(ChatParams(mirostat = 3)).contains("mirostat"))
        assertTrue(bad(ChatParams(mirostatTau = 0f)).contains("mirostatTau"))
        assertTrue(bad(ChatParams(mirostatEta = 2f)).contains("mirostatEta"))
        assertTrue(bad(ChatParams(typicalP = 0f)).contains("typicalP"))
        assertTrue(bad(ChatParams(penaltyLastN = -2)).contains("penaltyLastN"))
        assertTrue(bad(ChatParams(grammar = "root ::= foo")).contains("grammar"))
    }

    @Test fun defaultsKeepEverythingOff() {
        val d = ChatParams()
        assertEquals(0, d.mirostat); assertFalse(d.jsonMode); assertEquals("", d.grammar); assertEquals(1f, d.typicalP); assertEquals(64, d.penaltyLastN)
        assertNotNull(Gbnf.JSON)
    }
}
