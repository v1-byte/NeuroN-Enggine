package com.neuron.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull

/**
 * Utilitas grammar GBNF (format llama.cpp) untuk sampling terbatas:
 *  - [JSON]: grammar JSON bebas (mode JSON).
 *  - [validate]: pemeriksaan ringan sebelum dikirim ke native (parser asli di llama.cpp tetap menjadi hakim akhir).
 *  - [fromSchema]: JSON Schema (subset umum) -> GBNF, dipakai agar argumen tool call dijamin valid.
 *  - [resolve]: grammar efektif untuk [ChatParams].
 */
object Gbnf {
    const val JSON: String = """root   ::= object
value  ::= object | array | string | number | ("true" | "false" | "null") ws

object ::=
  "{" ws (
            string ":" ws value
    ("," ws string ":" ws value)*
  )? "}" ws

array  ::=
  "[" ws (
            value
    ("," ws value)*
  )? "]" ws

string ::=
  "\"" (
    [^"\\\x7F\x00-\x1F] |
    "\\" (["\\bfnrt] | "u" [0-9a-fA-F]{4})
  )* "\"" ws

number ::= ("-"? ([0-9] | [1-9] [0-9]{0,15})) ("." [0-9]+)? ([eE] [-+]? [0-9]{1,15})? ws

ws ::= | " " | "\n" [ \t]{0,20}
"""

    /** Grammar yang dipakai generate: [ChatParams.grammar] > JSON bawaan (jsonMode) > "" (tanpa grammar). */
    fun resolve(p: ChatParams): String = when {
        p.grammar.isNotBlank() -> p.grammar
        p.jsonMode -> JSON
        else -> ""
    }

    private val RULE_START = Regex("^([A-Za-z][A-Za-z0-9-]*)\\s*::=")
    private val IDENT = Regex("[A-Za-z][A-Za-z0-9-]*")

    /** Hapus komentar (# sampai akhir baris) di luar string dan kelas karakter. */
    private fun stripComment(line: String): String {
        var inStr = false; var inCls = false; var i = 0
        while (i < line.length) {
            val c = line[i]
            when {
                c == '\\' && (inStr || inCls) -> i++
                inStr -> if (c == '"') inStr = false
                inCls -> if (c == ']') inCls = false
                c == '"' -> inStr = true
                c == '[' -> inCls = true
                c == '#' -> return line.substring(0, i)
            }
            i++
        }
        return line
    }

    /** Nama aturan yang dirujuk oleh isi aturan (lewati literal "..." dan kelas karakter [...]). */
    private fun references(body: String): Pair<Set<String>, String?> {
        val refs = LinkedHashSet<String>()
        var i = 0; var depth = 0
        while (i < body.length) {
            val c = body[i]
            when {
                c == '"' -> {
                    i++
                    while (i < body.length && body[i] != '"') { if (body[i] == '\\') i++; i++ }
                    if (i >= body.length) return refs to "tanda kutip \" tidak ditutup"
                    i++
                }
                c == '[' -> {
                    i++
                    while (i < body.length && body[i] != ']') { if (body[i] == '\\') i++; i++ }
                    if (i >= body.length) return refs to "kelas karakter [ tidak ditutup"
                    i++
                }
                c == '<' -> {   // token <[id]> / <name>: bukan rujukan aturan
                    val e = body.indexOf('>', i)
                    if (e < 0) return refs to "token < tidak ditutup"
                    i = e + 1
                }
                c == '(' -> { depth++; i++ }
                c == ')' -> { depth--; if (depth < 0) return refs to "tanda ) berlebih"; i++ }
                c.isLetter() -> {
                    val m = IDENT.find(body, i)?.takeIf { it.range.first == i }
                    if (m == null) { i++ } else { refs += m.value; i = m.range.last + 1 }
                }
                else -> i++
            }
        }
        return refs to if (depth != 0) "tanda ( tidak ditutup" else null
    }

    /** null bila tampak valid; selain itu pesan berbahasa Indonesia. Bukan pengganti parser llama.cpp. */
    fun validate(grammar: String): String? {
        if (grammar.isBlank()) return null
        val rules = LinkedHashMap<String, StringBuilder>()
        var cur: StringBuilder? = null
        for (raw in grammar.lines()) {
            val line = stripComment(raw)
            if (line.isBlank()) continue
            val m = RULE_START.find(line)
            if (m != null) {
                val name = m.groupValues[1]
                if (rules.containsKey(name)) return "Aturan '$name' didefinisikan dua kali"
                cur = StringBuilder(line.substring(m.range.last + 1)); rules[name] = cur
            } else {
                if (cur == null) return "Baris di luar aturan: ${line.trim().take(40)}"
                cur.append('\n').append(line)
            }
        }
        if (!rules.containsKey("root")) return "Grammar harus punya aturan awal bernama 'root' (root ::= ...)"
        for ((name, body) in rules) {
            if (body.isBlank()) return "Aturan '$name' kosong"
            val (refs, err) = references(body.toString())
            if (err != null) return "Aturan '$name': $err"
            val missing = refs.firstOrNull { it !in rules }
            if (missing != null) return "Aturan '$name' merujuk '$missing' yang belum didefinisikan"
        }
        return null
    }

    /** Literal GBNF untuk teks apa adanya. */
    fun lit(s: String): String = buildString {
        append('"')
        for (c in s) when (c) {
            '\\' -> append("\\\\"); '"' -> append("\\\""); '\n' -> append("\\n"); '\r' -> append("\\r"); '\t' -> append("\\t")
            else -> append(c)
        }
        append('"')
    }

    /** Aturan `ws` (spasi opsional, terbatas) yang dirujuk semua aturan hasil [fromSchema]. Sertakan SEKALI per grammar. */
    const val WS_RULE: String = "ws ::= | \" \" | \"\\n\" [ \\t]{0,20}\n"

    /** Hasil konversi skema: [root] = nama aturan nilai; [rules] = definisi aturan pendukung (TANPA `ws`, lihat [WS_RULE]). */
    class SchemaRules(val root: String, val rules: String)

    /** Grammar mandiri untuk satu skema: `root ::= <nilai>` + aturan pendukung + ws. */
    fun schemaGrammar(schemaJson: String): String {
        val r = fromSchema(schemaJson)
        return "root ::= ${r.root}\n${r.rules}$WS_RULE"
    }

    /**
     * JSON Schema -> aturan GBNF. Didukung: type (object/array/string/number/integer/boolean/null, atau daftar type),
     * properties + required (objek tertutup, urutan mengikuti skema; properti opsional mengikuti yang wajib),
     * enum, const, items (+ minItems 0/1), anyOf/oneOf. Selain itu (mis. $ref, pattern) jatuh ke JSON bebas.
     * [prefix] mencegah tabrakan nama bila beberapa skema digabung ke satu grammar.
     */
    fun fromSchema(schemaJson: String, prefix: String = "s"): SchemaRules {
        val schema = if (schemaJson.isBlank()) JsonObject(emptyMap()) else Json.parseToJsonElement(schemaJson)
        val b = SchemaBuilder(prefix)
        val root = b.visit(schema)
        return SchemaRules(root, b.render())
    }

    private class SchemaBuilder(val prefix: String) {
        private val defs = LinkedHashMap<String, String>()
        private var n = 0
        private var needGeneric = false

        private fun fresh(): String = "$prefix${n++}"
        private fun add(body: String): String { val name = fresh(); defs[name] = body; return name }

        fun visit(s: JsonElement): String {
            val o = s as? JsonObject ?: return generic()
            o["const"]?.let { return add(lit(it.toString()) + " ws") }
            (o["enum"] as? JsonArray)?.let { arr ->
                if (arr.isEmpty()) return generic()
                return add(arr.joinToString(" | ") { lit(it.toString()) } .let { "($it) ws" })
            }
            ((o["anyOf"] ?: o["oneOf"]) as? JsonArray)?.let { arr ->
                if (arr.isEmpty()) return generic()
                return add(arr.joinToString(" | ") { visit(it) })
            }
            val t = o["type"]
            if (t is JsonArray) return add(t.joinToString(" | ") { visitType(it.let { x -> (x as? JsonPrimitive)?.content }, o) })
            return visitType((t as? JsonPrimitive)?.content, o)
        }

        private fun generic(): String { needGeneric = true; return "${prefix}value" }

        private fun visitType(type: String?, o: JsonObject): String = when (type) {
            "string" -> "${prefix}string".also { defs.putIfAbsent(it, STRING_BODY) }
            "number" -> "${prefix}number".also { defs.putIfAbsent(it, NUMBER_BODY) }
            "integer" -> "${prefix}integer".also { defs.putIfAbsent(it, INTEGER_BODY) }
            "boolean" -> "${prefix}boolean".also { defs.putIfAbsent(it, "(\"true\" | \"false\") ws") }
            "null" -> "${prefix}null".also { defs.putIfAbsent(it, "\"null\" ws") }
            "array" -> array(o)
            "object" -> obj(o)
            else -> if (o["properties"] is JsonObject) obj(o) else if (o["items"] != null) array(o) else generic()
        }

        private fun array(o: JsonObject): String {
            val item = o["items"]?.let { visit(it) } ?: generic()
            val min = (o["minItems"] as? JsonPrimitive)?.intOrNull ?: 0
            val inner = "$item (\",\" ws $item)*"
            return add(if (min >= 1) "\"[\" ws $inner \"]\" ws" else "\"[\" ws ($inner)? \"]\" ws")
        }

        private fun obj(o: JsonObject): String {
            val props = (o["properties"] as? JsonObject)
            if (props == null || props.isEmpty()) { needGeneric = true; return "${prefix}object" }
            val required = ((o["required"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content } ?: emptyList()).toSet()
            fun kv(k: String, v: JsonElement) = "${lit("\"" + k.replace("\\", "\\\\").replace("\"", "\\\"") + "\"")} ws \":\" ws ${visit(v)}"
            val req = props.filterKeys { it in required }.map { (k, v) -> kv(k, v) }
            val opt = props.filterKeys { it !in required }.map { (k, v) -> kv(k, v) }
            val body = StringBuilder("\"{\" ws ")
            if (req.isNotEmpty()) {
                body.append(req.joinToString(" \",\" ws "))
                opt.forEach { body.append(" (\",\" ws $it)?") }
            } else if (opt.isNotEmpty()) {
                // Semua opsional: urutan tetap, boleh melewati properti. first(i) ::= kv_i tail(i+1) | first(i+1)
                val firsts = opt.indices.map { fresh() }
                for (i in opt.indices) {
                    val tail = (i + 1 until opt.size).joinToString(" ") { "(\",\" ws ${opt[it]})?" }
                    val alt = if (i + 1 < opt.size) " | ${firsts[i + 1]}" else ""
                    defs[firsts[i]] = (opt[i] + (if (tail.isEmpty()) "" else " $tail")) + alt
                }
                body.append("(${firsts[0]})?")
            }
            body.append(" \"}\" ws")
            return add(body.toString())
        }

        fun render(): String = buildString {
            for ((k, v) in defs) append("$k ::= $v\n")
            if (needGeneric) {
                append("${prefix}value ::= ${prefix}object | ${prefix}array | ${prefix}string | ${prefix}number | (\"true\" | \"false\" | \"null\") ws\n")
                if (!defs.containsKey("${prefix}object")) append("${prefix}object ::= \"{\" ws (${prefix}string \":\" ws ${prefix}value (\",\" ws ${prefix}string \":\" ws ${prefix}value)*)? \"}\" ws\n")
                if (!defs.containsKey("${prefix}array")) append("${prefix}array ::= \"[\" ws (${prefix}value (\",\" ws ${prefix}value)*)? \"]\" ws\n")
                if (!defs.containsKey("${prefix}string")) append("${prefix}string ::= $STRING_BODY\n")
                if (!defs.containsKey("${prefix}number")) append("${prefix}number ::= $NUMBER_BODY\n")
            }
        }
    }

    private const val STRING_BODY = "\"\\\"\" ([^\"\\\\\\x7F\\x00-\\x1F] | \"\\\\\" ([\"\\\\bfnrt] | \"u\" [0-9a-fA-F]{4}))* \"\\\"\" ws"
    private const val INTEGER_BODY = "(\"-\"? ([0-9] | [1-9] [0-9]{0,15})) ws"
    private const val NUMBER_BODY = "(\"-\"? ([0-9] | [1-9] [0-9]{0,15})) (\".\" [0-9]+)? ([eE] [-+]? [0-9]{1,15})? ws"
}
