package com.neuron.engine

import java.math.BigDecimal
import java.time.LocalDateTime

/** Kesalahan sintaks atau runtime pada template Jinja (termasuk `raise_exception(...)` dari template itu sendiri). */
class JinjaException(message: String) : Exception(message)

/**
 * Interpreter Jinja minimal untuk `chat_template` model (format HuggingFace), tanpa dependensi Android/JNI.
 *
 * Perilaku disamakan dengan `ImmutableSandboxedEnvironment(trim_blocks=True, lstrip_blocks=True)` + ekstensi
 * `loopcontrols` yang dipakai transformers, sehingga template bawaan model (Llama, Qwen, Gemma, Mistral,
 * Phi, DeepSeek, dll.) menghasilkan teks yang sama.
 *
 * Didukung:
 * - `{{ ... }}`, `{% ... %}`, `{# ... #}`, `{%- -%}`, `{% raw %}`.
 * - `if/elif/else`, `for` (+ `else`, filter `if`, `loop.*`, `break`/`continue`), `set` (termasuk `ns.x = ...`
 *   dan blok `set ... endset`), `macro`, `do`, `generation`.
 * - Ekspresi: literal, list, dict, atribut, indeks, slice, panggilan, filter, `is`-test, `in`/`not in`, `~`,
 *   aritmetika, `and`/`or`/`not`, ekspresi kondisional `a if c else b`.
 * - Fungsi: `namespace`, `range`, `dict`, `raise_exception`, `strftime_now`.
 * - Metode string/list/dict gaya Python (`strip`, `split`, `startswith`, `items`, ...).
 *
 * Tidak didukung (melempar [JinjaException]): `include`, `import`, `extends`, `block`, `call`, `filter`-blok, `for ... recursive`.
 *
 * Template tidak dipercaya: ada batas langkah, kedalaman macro, dan ukuran keluaran supaya template buruk tidak
 * membekukan aplikasi. Tidak ada refleksi; hanya fungsi bawaan di bawah yang bisa dipanggil.
 */
class JinjaTemplate private constructor(private val nodes: List<Node>) {

    companion object {
        const val MAX_STEPS = 3_000_000
        const val MAX_OUTPUT = 8_000_000
        const val MAX_MACRO_DEPTH = 48

        /** Waktu untuk `strftime_now`; bisa diganti pada tes. */
        @Volatile var clock: () -> LocalDateTime = { LocalDateTime.now() }

        /** Parse [source]; melempar [JinjaException] bila sintaks salah. */
        fun parse(source: String): JinjaTemplate = JinjaTemplate(TParser(lexTemplate(source)).parseBody(emptySet()))

        /** Teks ini tampak seperti Jinja (bukan sekadar nama template bawaan llama.cpp seperti "chatml")? */
        fun looksLikeJinja(text: String): Boolean = text.contains("{%") || text.contains("{{")

        /** Ubah nilai Kotlin (Map/List/String/Number/Boolean/null) menjadi JSON gaya `json.dumps(ensure_ascii=False)`. */
        fun toJson(v: Any?, indent: Int? = null): String = StringBuilder().also { jsonWrite(it, v, indent, 0) }.toString()
    }

    /** Render dengan variabel [vars]. Nilai yang boleh: String, Long/Int/Double, Boolean, null, List, Map<String, Any?>. */
    fun render(vars: Map<String, Any?>): String {
        val r = Runner(vars)
        r.exec(nodes)
        return r.out.toString()
    }

    // ---------------------------------------------------------------- Lexer template

    internal sealed class Lex
    internal class LText(val s: String) : Lex()
    internal class LVar(val s: String) : Lex()
    internal class LBlock(val s: String) : Lex()
}

// ==================================================================== lexer template

private val TAG_START = Regex("\\{\\{|\\{%|\\{#")
private val END_RAW = Regex("\\{%[-+]?\\s*endraw\\s*[-+]?%\\}")

private fun findTagEnd(src: String, from: Int, close: String): Int {
    var i = from
    var q = '\u0000'
    var depth = 0   // kurung kurawal literal dict: "}}" di dalam {...} bukan penutup tag
    while (i < src.length) {
        val c = src[i]
        if (q != '\u0000') {
            if (c == '\\') i++ else if (c == q) q = '\u0000'
        } else if (c == '"' || c == '\'') q = c
        else if (depth == 0 && src.startsWith(close, i)) return i
        else if (c == '{') depth++
        else if (c == '}' && depth > 0) depth--
        i++
    }
    return -1
}

private fun lexTemplate(srcIn: String): List<JinjaTemplate.Lex> {
    val src = if (srcIn.endsWith("\r\n")) srcIn.dropLast(2) else if (srcIn.endsWith("\n")) srcIn.dropLast(1) else srcIn
    val out = ArrayList<JinjaTemplate.Lex>()
    val n = src.length
    var i = 0
    var lineStart = true     // posisi i ada di awal baris (untuk lstrip_blocks)
    var stripNext = false    // tag sebelumnya berakhir dengan '-'
    while (i < n) {
        val m = TAG_START.find(src, i)
        var text = if (m == null) src.substring(i) else src.substring(i, m.range.first)
        val atLine = lineStart
        if (stripNext) { text = text.trimStart(); stripNext = false }
        if (m == null) { if (text.isNotEmpty()) out += JinjaTemplate.LText(text); break }
        val kind = m.value
        val bodyStart = m.range.last + 1
        val close = when (kind) { "{{" -> "}}"; "{%" -> "%}"; else -> "#}" }
        val end = if (kind == "{#") src.indexOf("#}", bodyStart) else findTagEnd(src, bodyStart, close)
        if (end < 0) throw JinjaException("Tag '$kind' tidak ditutup (butuh '$close').")
        var raw = src.substring(bodyStart, end)
        var next = end + 2
        var lstripMark = false
        var plusMark = false
        var rstripMark = false
        if (raw.startsWith("-")) { lstripMark = true; raw = raw.substring(1) }
        else if (raw.startsWith("+")) { plusMark = true; raw = raw.substring(1) }
        if (raw.endsWith("-")) { rstripMark = true; raw = raw.dropLast(1) }
        if (lstripMark) text = text.trimEnd()
        else if (kind != "{{" && !plusMark) {
            val nl = text.lastIndexOf('\n')
            val tail = if (nl >= 0) text.substring(nl + 1) else text
            if ((nl >= 0 || atLine) && tail.all { it == ' ' || it == '\t' }) text = text.substring(0, text.length - tail.length)
        }
        if (text.isNotEmpty()) out += JinjaTemplate.LText(text)
        when (kind) {
            "{{" -> out += JinjaTemplate.LVar(raw)
            "{%" -> if (raw.trim() == "raw") {
                val e2 = END_RAW.find(src, next) ?: throw JinjaException("{% raw %} tidak ditutup dengan {% endraw %}.")
                var body = src.substring(next, e2.range.first)
                if (rstripMark) body = body.trimStart()
                if (e2.value.startsWith("{%-")) body = body.trimEnd()
                if (body.isNotEmpty()) out += JinjaTemplate.LText(body)
                next = e2.range.last + 1
                rstripMark = e2.value.endsWith("-%}")
            } else out += JinjaTemplate.LBlock(raw.trim())
            else -> {}
        }
        i = next
        lineStart = false
        if (kind != "{{" && !rstripMark) {
            if (src.startsWith("\r\n", i)) { i += 2; lineStart = true }
            else if (src.startsWith("\n", i)) { i += 1; lineStart = true }
        }
        if (rstripMark) stripNext = true
    }
    return out
}

// ==================================================================== lexer ekspresi

private enum class T { NAME, NUM, STR, OP, END }
private class Tok(val t: T, val s: String, val v: Any? = null)

private val OPS2 = setOf("==", "!=", "<=", ">=", "//", "**")
private const val OPS1 = "+-*/%<>=()[]{},.:|~"

private fun lexExpr(src: String): List<Tok> {
    val out = ArrayList<Tok>()
    var i = 0
    val n = src.length
    while (i < n) {
        val c = src[i]
        when {
            c.isWhitespace() -> i++
            c.isLetter() || c == '_' -> {
                var j = i + 1
                while (j < n && (src[j].isLetterOrDigit() || src[j] == '_')) j++
                out += Tok(T.NAME, src.substring(i, j)); i = j
            }
            c.isDigit() -> {
                var j = i
                while (j < n && src[j].isDigit()) j++
                var isFloat = false
                if (j + 1 < n && src[j] == '.' && src[j + 1].isDigit()) {
                    isFloat = true; j++
                    while (j < n && src[j].isDigit()) j++
                }
                if (j < n && (src[j] == 'e' || src[j] == 'E')) {
                    var k = j + 1
                    if (k < n && (src[k] == '+' || src[k] == '-')) k++
                    if (k < n && src[k].isDigit()) { while (k < n && src[k].isDigit()) k++; j = k; isFloat = true }
                }
                val s = src.substring(i, j)
                val v: Any = if (isFloat) s.toDouble() else (s.toLongOrNull() ?: s.toDouble())
                out += Tok(T.NUM, s, v); i = j
            }
            c == '"' || c == '\'' -> {
                val sb = StringBuilder()
                var j = i + 1
                var closed = false
                while (j < n) {
                    val d = src[j]
                    if (d == '\\' && j + 1 < n) {
                        val e = src[j + 1]
                        when (e) {
                            'n' -> sb.append('\n'); 't' -> sb.append('\t'); 'r' -> sb.append('\r')
                            'b' -> sb.append('\b'); 'f' -> sb.append('\u000c'); '0' -> sb.append('\u0000')
                            'x' -> if (j + 3 < n && src.substring(j + 2, j + 4).all { it.isLetterOrDigit() }) {
                                sb.append(src.substring(j + 2, j + 4).toInt(16).toChar()); j += 2
                            } else sb.append("\\x")
                            'u' -> if (j + 5 < n && src.substring(j + 2, j + 6).all { it.isLetterOrDigit() }) {
                                sb.append(src.substring(j + 2, j + 6).toInt(16).toChar()); j += 4
                            } else sb.append("\\u")
                            else -> sb.append(e)
                        }
                        j += 2
                    } else if (d == c) { closed = true; j++; break }
                    else { sb.append(d); j++ }
                }
                if (!closed) throw JinjaException("String tidak ditutup: ${src.substring(i).take(30)}")
                out += Tok(T.STR, sb.toString(), sb.toString()); i = j
            }
            i + 1 < n && src.substring(i, i + 2) in OPS2 -> { out += Tok(T.OP, src.substring(i, i + 2)); i += 2 }
            OPS1.indexOf(c) >= 0 -> { out += Tok(T.OP, c.toString()); i++ }
            else -> throw JinjaException("Karakter tidak dikenal di ekspresi: '$c'")
        }
    }
    out += Tok(T.END, "")
    return out
}

// ==================================================================== AST

internal sealed class Node
internal class TextN(val s: String) : Node()
internal class OutN(val e: Expr) : Node()
internal class IfN(val conds: List<Pair<Expr, List<Node>>>, val orelse: List<Node>) : Node()
internal class ForN(val targets: List<String>, val iter: Expr, val cond: Expr?, val body: List<Node>, val orelse: List<Node>) : Node()
internal class SetN(val targets: List<Expr>, val value: Expr) : Node()
internal class SetBlockN(val name: String, val body: List<Node>) : Node()
internal class MacroN(val name: String, val params: List<Pair<String, Expr?>>, val body: List<Node>) : Node()
internal class DoN(val e: Expr) : Node()
internal class BlockN(val body: List<Node>) : Node()
internal object BreakN : Node()
internal object ContinueN : Node()

internal sealed class Expr
internal class Const(val v: Any?) : Expr()
internal class NameE(val n: String) : Expr()
internal class ListE(val items: List<Expr>) : Expr()
internal class DictE(val items: List<Pair<Expr, Expr>>) : Expr()
internal class AttrE(val o: Expr, val name: String) : Expr()
internal class IdxE(val o: Expr, val i: Expr) : Expr()
internal class SliceE(val o: Expr, val a: Expr?, val b: Expr?, val c: Expr?) : Expr()
internal class CallE(val f: Expr, val args: List<Expr>, val kw: List<Pair<String, Expr>>) : Expr()
internal class FilterE(val o: Expr, val name: String, val args: List<Expr>, val kw: List<Pair<String, Expr>>) : Expr()
internal class TestE(val o: Expr, val name: String, val args: List<Expr>, val neg: Boolean) : Expr()
internal class UnE(val op: String, val e: Expr) : Expr()
internal class BinE(val op: String, val l: Expr, val r: Expr) : Expr()
internal class BoolE(val isAnd: Boolean, val l: Expr, val r: Expr) : Expr()
internal class CmpE(val first: Expr, val ops: List<Pair<String, Expr>>) : Expr()
internal class CondE(val t: Expr, val c: Expr, val f: Expr?) : Expr()

// ==================================================================== parser ekspresi

private val RESERVED = setOf("and", "or", "not", "if", "else", "is", "in", "elif")

private class Parser(val toks: List<Tok>, var p: Int = 0) {
    fun peek(): Tok = toks[p]
    fun next(): Tok = toks[p].also { if (p < toks.size - 1) p++ }
    fun isOp(s: String) = peek().t == T.OP && peek().s == s
    fun isName(s: String) = peek().t == T.NAME && peek().s == s
    fun acceptOp(s: String): Boolean = if (isOp(s)) { next(); true } else false
    fun expectOp(s: String) { if (!acceptOp(s)) fail("'$s'") }
    fun atEnd() = peek().t == T.END
    fun expectEnd() { if (!atEnd()) fail("akhir ekspresi") }
    fun fail(expected: String): Nothing =
        throw JinjaException("Sintaks Jinja salah: diharapkan $expected, ditemukan '${peek().s.ifEmpty { "akhir" }}'.")

    fun parseExpr(): Expr = parseCond()

    fun parseCond(): Expr {
        val t = parseOr()
        if (isName("if")) {
            next()
            val c = parseOr()
            var f: Expr? = null
            if (isName("else")) { next(); f = parseCond() }
            return CondE(t, c, f)
        }
        return t
    }

    fun parseOr(): Expr {
        var l = parseAnd()
        while (isName("or")) { next(); l = BoolE(false, l, parseAnd()) }
        return l
    }

    fun parseAnd(): Expr {
        var l = parseNot()
        while (isName("and")) { next(); l = BoolE(true, l, parseNot()) }
        return l
    }

    fun parseNot(): Expr {
        if (isName("not")) { next(); return UnE("not", parseNot()) }
        return parseCompare()
    }

    fun parseCompare(): Expr {
        val first = parseAdd()
        val ops = ArrayList<Pair<String, Expr>>()
        while (true) {
            val t = peek()
            val op = when {
                t.t == T.OP && t.s in setOf("==", "!=", "<", ">", "<=", ">=") -> { next(); t.s }
                t.t == T.NAME && t.s == "in" -> { next(); "in" }
                t.t == T.NAME && t.s == "not" && toks[p + 1].t == T.NAME && toks[p + 1].s == "in" -> { next(); next(); "not in" }
                else -> break
            }
            ops += op to parseAdd()
        }
        return if (ops.isEmpty()) first else CmpE(first, ops)
    }

    fun parseAdd(): Expr {
        var l = parseConcat()
        while (isOp("+") || isOp("-")) { val op = next().s; l = BinE(op, l, parseConcat()) }
        return l
    }

    fun parseConcat(): Expr {
        var l = parseMul()
        while (isOp("~")) { next(); l = BinE("~", l, parseMul()) }
        return l
    }

    fun parseMul(): Expr {
        var l = parsePow()
        while (isOp("*") || isOp("/") || isOp("//") || isOp("%")) { val op = next().s; l = BinE(op, l, parsePow()) }
        return l
    }

    fun parsePow(): Expr {
        var l = parseUnary()
        while (isOp("**")) { next(); l = BinE("**", l, parseUnary()) }
        return l
    }

    /** Seperti Jinja: filter/test mengikat lebih longgar dari tanda minus (`-3|abs` = `(-3)|abs`). */
    fun parseUnary(withFilter: Boolean = true): Expr {
        val base: Expr = when {
            isOp("-") -> { next(); UnE("-", parseUnary(false)) }
            isOp("+") -> { next(); UnE("+", parseUnary(false)) }
            else -> parsePostfix()
        }
        return if (withFilter) parseFilterChain(base) else base
    }

    fun parseFilterChain(start: Expr): Expr {
        var e = start
        while (true) {
            if (isOp("|")) {
                next()
                val name = next().also { if (it.t != T.NAME) fail("nama filter") }.s
                var args = emptyList<Expr>(); var kw = emptyList<Pair<String, Expr>>()
                if (isOp("(")) { val a = parseArgs(); args = a.first; kw = a.second }
                e = FilterE(e, name, args, kw)
            } else if (isName("is")) {
                next()
                var neg = false
                if (isName("not")) { next(); neg = true }
                val name = next().also { if (it.t != T.NAME) fail("nama test") }.s
                val args = ArrayList<Expr>()
                if (isOp("(")) args += parseArgs().first
                else {
                    val t = peek()
                    if (t.t == T.NUM || t.t == T.STR || (t.t == T.NAME && t.s !in RESERVED)) args += parsePostfix()
                }
                e = TestE(e, name, args, neg)
            } else break
        }
        return e
    }

    fun parseArgs(): Pair<List<Expr>, List<Pair<String, Expr>>> {
        expectOp("(")
        val args = ArrayList<Expr>()
        val kw = ArrayList<Pair<String, Expr>>()
        while (!isOp(")")) {
            if (peek().t == T.NAME && toks[p + 1].t == T.OP && toks[p + 1].s == "=") {
                val k = next().s; next(); kw += k to parseExpr()
            } else {
                if (kw.isNotEmpty()) fail("argumen kata kunci setelah posisional")
                args += parseExpr()
            }
            if (!acceptOp(",")) break
        }
        expectOp(")")
        return args to kw
    }

    fun parsePostfix(): Expr {
        var e = parsePrimary()
        while (true) {
            if (isOp(".")) {
                next()
                val t = next()
                e = when (t.t) {
                    T.NAME -> AttrE(e, t.s)
                    T.NUM -> IdxE(e, Const(t.v))
                    else -> fail("nama atribut")
                }
            } else if (isOp("[")) {
                next()
                var a: Expr? = null
                if (!isOp(":")) a = parseExpr()
                if (isOp(":")) {
                    next()
                    var b: Expr? = null; var c: Expr? = null
                    if (!isOp("]") && !isOp(":")) b = parseExpr()
                    if (acceptOp(":")) { if (!isOp("]")) c = parseExpr() }
                    expectOp("]")
                    e = SliceE(e, a, b, c)
                } else {
                    expectOp("]")
                    e = IdxE(e, a ?: fail("indeks"))
                }
            } else if (isOp("(")) {
                val a = parseArgs()
                e = CallE(e, a.first, a.second)
            } else break
        }
        return e
    }

    fun parsePrimary(): Expr {
        val t = next()
        when (t.t) {
            T.NAME -> return when (t.s) {
                "true", "True" -> Const(true)
                "false", "False" -> Const(false)
                "none", "None" -> Const(null)
                else -> NameE(t.s)
            }
            T.NUM -> return Const(t.v)
            T.STR -> {
                var s = t.s
                while (peek().t == T.STR) s += next().s
                return Const(s)
            }
            T.OP -> when (t.s) {
                "(" -> {
                    if (acceptOp(")")) return ListE(emptyList())
                    val first = parseExpr()
                    if (isOp(",")) {
                        val items = arrayListOf(first)
                        while (acceptOp(",")) { if (isOp(")")) break; items += parseExpr() }
                        expectOp(")")
                        return ListE(items)
                    }
                    expectOp(")")
                    return first
                }
                "[" -> {
                    val items = ArrayList<Expr>()
                    while (!isOp("]")) { items += parseExpr(); if (!acceptOp(",")) break }
                    expectOp("]")
                    return ListE(items)
                }
                "{" -> {
                    val items = ArrayList<Pair<Expr, Expr>>()
                    while (!isOp("}")) {
                        val k = parseExpr(); expectOp(":"); items += k to parseExpr()
                        if (!acceptOp(",")) break
                    }
                    expectOp("}")
                    return DictE(items)
                }
            }
            T.END -> {}
        }
        if (t.t != T.END) p--
        fail("ekspresi")
    }
}

// ==================================================================== parser template

private class TParser(val lex: List<JinjaTemplate.Lex>) {
    var p = 0
    var lastStop: List<Tok> = emptyList()

    fun parseBody(stops: Set<String>): List<Node> {
        val nodes = ArrayList<Node>()
        while (p < lex.size) {
            when (val l = lex[p++]) {
                is JinjaTemplate.LText -> nodes += TextN(l.s)
                is JinjaTemplate.LVar -> {
                    val ps = Parser(lexExpr(l.s))
                    val e = ps.parseExpr(); ps.expectEnd()
                    nodes += OutN(e)
                }
                is JinjaTemplate.LBlock -> {
                    val toks = lexExpr(l.s)
                    if (toks[0].t != T.NAME) throw JinjaException("Tag {% ${l.s} %} tidak valid.")
                    val kw = toks[0].s
                    if (kw in stops) { lastStop = toks; return nodes }
                    nodes += statement(kw, Parser(toks, 1))
                }
            }
        }
        if (stops.isNotEmpty()) throw JinjaException("Blok tidak ditutup; diharapkan {% ${stops.first()} %}.")
        return nodes
    }

    fun statement(kw: String, ps: Parser): Node = when (kw) {
        "if" -> {
            val conds = ArrayList<Pair<Expr, List<Node>>>()
            var orelse: List<Node> = emptyList()
            var cond = ps.parseExpr(); ps.expectEnd()
            while (true) {
                val body = parseBody(setOf("elif", "else", "endif"))
                conds += cond to body
                val stop = lastStop
                when (stop[0].s) {
                    "elif" -> { val q = Parser(stop, 1); cond = q.parseExpr(); q.expectEnd() }
                    "else" -> { orelse = parseBody(setOf("endif")); break }
                    else -> break
                }
            }
            IfN(conds, orelse)
        }
        "for" -> {
            val targets = ArrayList<String>()
            val paren = ps.acceptOp("(")
            while (true) {
                val t = ps.next()
                if (t.t != T.NAME) ps.fail("nama variabel for")
                targets += t.s
                if (!ps.acceptOp(",")) break
            }
            if (paren) ps.expectOp(")")
            if (!ps.isName("in")) ps.fail("'in'")
            ps.next()
            val iter = ps.parseOr()
            var cond: Expr? = null
            if (ps.isName("if")) { ps.next(); cond = ps.parseOr() }
            if (ps.isName("recursive")) throw JinjaException("'for ... recursive' belum didukung.")
            ps.expectEnd()
            val body = parseBody(setOf("else", "endfor"))
            var orelse: List<Node> = emptyList()
            if (lastStop[0].s == "else") orelse = parseBody(setOf("endfor"))
            ForN(targets, iter, cond, body, orelse)
        }
        "set" -> {
            val targets = arrayListOf(ps.parsePostfix())
            while (ps.acceptOp(",")) targets += ps.parsePostfix()
            if (ps.acceptOp("=")) {
                var v = ps.parseExpr()
                if (ps.isOp(",")) {
                    val items = arrayListOf(v)
                    while (ps.acceptOp(",")) items += ps.parseExpr()
                    v = ListE(items)
                }
                ps.expectEnd()
                SetN(targets, v)
            } else {
                ps.expectEnd()
                val name = (targets.singleOrNull() as? NameE)?.n ?: throw JinjaException("{% set %} blok butuh satu nama variabel.")
                val body = parseBody(setOf("endset"))
                SetBlockN(name, body)
            }
        }
        "macro" -> {
            val name = ps.next().also { if (it.t != T.NAME) ps.fail("nama macro") }.s
            val params = ArrayList<Pair<String, Expr?>>()
            ps.expectOp("(")
            while (!ps.isOp(")")) {
                val pn = ps.next().also { if (it.t != T.NAME) ps.fail("nama parameter") }.s
                params += pn to (if (ps.acceptOp("=")) ps.parseExpr() else null)
                if (!ps.acceptOp(",")) break
            }
            ps.expectOp(")"); ps.expectEnd()
            MacroN(name, params, parseBody(setOf("endmacro")))
        }
        "break" -> BreakN
        "continue" -> ContinueN
        "do" -> DoN(ps.parseExpr().also { ps.expectEnd() })
        "generation" -> BlockN(parseBody(setOf("endgeneration")))
        "include", "import", "from", "extends", "block", "call", "filter", "with", "autoescape" ->
            throw JinjaException("Pernyataan Jinja '$kw' belum didukung.")
        else -> throw JinjaException("Tag Jinja tidak dikenal atau tidak pada tempatnya: '$kw'.")
    }
}

// ==================================================================== nilai runtime

internal object Undef { override fun toString() = "" }

internal class Namespace(val map: LinkedHashMap<String, Any?> = LinkedHashMap())

internal class Builtin(val name: String, val fn: (List<Any?>, Map<String, Any?>) -> Any?)

internal class Macro(val name: String, val params: List<Pair<String, Expr?>>, val body: List<Node>, val closure: List<MutableMap<String, Any?>>)

private object BreakSignal : RuntimeException() { override fun fillInStackTrace(): Throwable = this }
private object ContinueSignal : RuntimeException() { override fun fillInStackTrace(): Throwable = this }

private fun fail(msg: String): Nothing = throw JinjaException(msg)

private fun truthy(v: Any?): Boolean = when (v) {
    null, Undef -> false
    is Boolean -> v
    is String -> v.isNotEmpty()
    is Long -> v != 0L
    is Int -> v != 0
    is Double -> v != 0.0
    is List<*> -> v.isNotEmpty()
    is Map<*, *> -> v.isNotEmpty()
    is Namespace -> true
    else -> true
}

private fun pyFloat(d: Double): String {
    if (d.isNaN()) return "nan"
    if (d.isInfinite()) return if (d > 0) "inf" else "-inf"
    if (d == Math.floor(d) && Math.abs(d) < 1e16) return d.toLong().toString() + ".0"
    val s = d.toString()
    val a = Math.abs(d)
    if (a >= 1e-4 && a < 1e16) return if (s.contains('E')) BigDecimal(s).toPlainString() else s
    // Gaya Python: 1.5e-07, 1e+16
    val bd = BigDecimal(s)
    val unscaled = bd.unscaledValue().abs().toString().trimEnd('0').ifEmpty { "0" }
    val exp = bd.precision() - bd.scale() - 1
    val mant = if (unscaled.length > 1) unscaled[0] + "." + unscaled.substring(1) else unscaled
    return (if (d < 0) "-" else "") + mant + "e" + (if (exp < 0) "-" else "+") + Math.abs(exp).toString().padStart(2, '0')
}

private fun pyRepr(v: Any?): String = when (v) {
    is String -> {
        val q = if (v.contains('\'') && !v.contains('"')) '"' else '\''
        buildString {
            append(q)
            for (c in v) when {
                c == q || c == '\\' -> append('\\').append(c)
                c == '\n' -> append("\\n"); c == '\t' -> append("\\t"); c == '\r' -> append("\\r")
                else -> append(c)
            }
            append(q)
        }
    }
    is List<*> -> v.joinToString(", ", "[", "]") { pyRepr(it) }
    is Map<*, *> -> v.entries.joinToString(", ", "{", "}") { pyRepr(it.key) + ": " + pyRepr(it.value) }
    else -> pyStr(v)
}

internal fun pyStr(v: Any?): String = when (v) {
    null -> "None"
    Undef -> ""
    is Boolean -> if (v) "True" else "False"
    is String -> v
    is Double -> pyFloat(v)
    is Float -> pyFloat(v.toDouble())
    is Long, is Int -> v.toString()
    is List<*> -> pyRepr(v)
    is Map<*, *> -> pyRepr(v)
    is Namespace -> "<Namespace " + pyRepr(v.map) + ">"
    else -> v.toString()
}

private fun isNum(v: Any?) = v is Long || v is Int || v is Double || v is Float
private fun isIntV(v: Any?) = v is Long || v is Int
private fun numD(v: Any?): Double = when (v) {
    is Long -> v.toDouble(); is Int -> v.toDouble(); is Double -> v; is Float -> v.toDouble()
    is Boolean -> if (v) 1.0 else 0.0
    else -> fail("Bukan angka: ${pyRepr(v)}")
}
private fun numL(v: Any?): Long = when (v) {
    is Long -> v; is Int -> v.toLong(); is Boolean -> if (v) 1L else 0L
    is Double -> v.toLong(); is Float -> v.toLong()
    else -> fail("Bukan bilangan bulat: ${pyRepr(v)}")
}
private fun numLike(v: Any?) = isNum(v) || v is Boolean

private fun pyEq(a: Any?, b: Any?): Boolean {
    if (a === b) return true
    if (numLike(a) && numLike(b)) {
        return if (isIntV(a) && isIntV(b) || a is Boolean && b is Boolean) numL(a) == numL(b) else numD(a) == numD(b)
    }
    if (a is List<*> && b is List<*>) return a.size == b.size && a.indices.all { pyEq(a[it], b[it]) }
    if (a is Map<*, *> && b is Map<*, *>) return a.size == b.size && a.all { (k, v) -> b.containsKey(k) && pyEq(v, b[k]) }
    if (a == Undef || b == Undef) return false
    return a == b
}

private fun pyCmp(a: Any?, b: Any?): Int {
    if (numLike(a) && numLike(b)) return if (isIntV(a) && isIntV(b)) numL(a).compareTo(numL(b)) else numD(a).compareTo(numD(b))
    if (a is String && b is String) return a.compareTo(b)
    if (a is List<*> && b is List<*>) {
        for (i in 0 until minOf(a.size, b.size)) { val c = pyCmp(a[i], b[i]); if (c != 0) return c }
        return a.size.compareTo(b.size)
    }
    fail("Tidak bisa membandingkan ${pyRepr(a)} dengan ${pyRepr(b)}")
}

private fun contains(container: Any?, item: Any?): Boolean = when (container) {
    is String -> if (item is String) container.contains(item) else fail("'in <string>' butuh string")
    is List<*> -> container.any { pyEq(it, item) }
    is Map<*, *> -> container.containsKey(item)
    is Namespace -> container.map.containsKey(item)
    Undef -> false
    else -> fail("Tidak bisa memakai 'in' pada ${pyRepr(container)}")
}

private fun jsonWrite(sb: StringBuilder, v: Any?, indent: Int?, level: Int) {
    fun nl(l: Int) { if (indent != null) { sb.append('\n'); repeat(l * indent) { sb.append(' ') } } }
    when (v) {
        null -> sb.append("null")
        is Boolean -> sb.append(if (v) "true" else "false")
        is Long, is Int -> sb.append(v.toString())
        is Double, is Float -> { val d = numD(v); if (d.isNaN() || d.isInfinite()) fail("tojson: angka tidak valid") else sb.append(pyFloat(d)) }
        is String -> {
            sb.append('"')
            for (c in v) when {
                c == '"' -> sb.append("\\\""); c == '\\' -> sb.append("\\\\")
                c == '\n' -> sb.append("\\n"); c == '\r' -> sb.append("\\r"); c == '\t' -> sb.append("\\t")
                c == '\b' -> sb.append("\\b"); c == '\u000c' -> sb.append("\\f")
                c < ' ' -> sb.append(String.format("\\u%04x", c.code))
                else -> sb.append(c)
            }
            sb.append('"')
        }
        is List<*> -> {
            if (v.isEmpty()) { sb.append("[]"); return }
            sb.append('[')
            v.forEachIndexed { i, x ->
                if (i > 0) sb.append(if (indent != null) "," else ", ")
                nl(level + 1); jsonWrite(sb, x, indent, level + 1)
            }
            nl(level); sb.append(']')
        }
        is Map<*, *> -> {
            if (v.isEmpty()) { sb.append("{}"); return }
            sb.append('{')
            var i = 0
            for ((k, x) in v) {
                if (i++ > 0) sb.append(if (indent != null) "," else ", ")
                nl(level + 1); jsonWrite(sb, pyStr(k), null, 0); sb.append(": "); jsonWrite(sb, x, indent, level + 1)
            }
            nl(level); sb.append('}')
        }
        Undef -> fail("tojson: variabel tidak terdefinisi")
        else -> fail("tojson: tipe tidak didukung")
    }
}

// ==================================================================== runner

private class Runner(vars: Map<String, Any?>) {
    val out = StringBuilder()
    private var steps = 0
    private var depth = 0
    private var scopes = ArrayList<MutableMap<String, Any?>>()

    init {
        val g = HashMap<String, Any?>()
        g["namespace"] = Builtin("namespace") { a, kw ->
            if (a.isNotEmpty()) fail("namespace() hanya menerima argumen kata kunci")
            Namespace(LinkedHashMap(kw))
        }
        g["range"] = Builtin("range") { a, _ -> range(a) }
        g["dict"] = Builtin("dict") { a, kw ->
            val m = LinkedHashMap<String, Any?>()
            (a.firstOrNull() as? Map<*, *>)?.forEach { (k, v) -> m[pyStr(k)] = v }
            m.putAll(kw); m
        }
        g["raise_exception"] = Builtin("raise_exception") { a, _ -> fail(a.firstOrNull()?.let { pyStr(it) } ?: "raise_exception") }
        g["strftime_now"] = Builtin("strftime_now") { a, _ -> strftime(pyStr(a.firstOrNull() ?: ""), JinjaTemplate.clock()) }
        scopes.add(g)
        scopes.add(HashMap(vars))
    }

    private fun step() {
        if (++steps > JinjaTemplate.MAX_STEPS) fail("Template terlalu berat (melebihi ${JinjaTemplate.MAX_STEPS} langkah); kemungkinan perulangan tak berujung.")
    }

    private fun emit(s: String) {
        out.append(s)
        if (out.length > JinjaTemplate.MAX_OUTPUT) fail("Keluaran template terlalu besar.")
    }

    private fun lookup(n: String): Any? {
        for (i in scopes.indices.reversed()) { val s = scopes[i]; if (s.containsKey(n)) return s[n] }
        return Undef
    }

    // ---------------------------------------------------------- statements

    fun exec(nodes: List<Node>) { for (n in nodes) execNode(n) }

    private fun execNode(n: Node) {
        step()
        when (n) {
            is TextN -> emit(n.s)
            is OutN -> emit(pyStr(eval(n.e)))
            is IfN -> {
                for ((c, body) in n.conds) if (truthy(eval(c))) { exec(body); return }
                exec(n.orelse)
            }
            is ForN -> execFor(n)
            is SetN -> assign(n)
            is SetBlockN -> {
                val saved = StringBuilder(out); out.setLength(0)
                try { exec(n.body) } catch (t: Throwable) { out.setLength(0); out.append(saved); throw t }
                val text = out.toString(); out.setLength(0); out.append(saved)
                scopes.last()[n.name] = text
            }
            is MacroN -> scopes.last()[n.name] = Macro(n.name, n.params, n.body, ArrayList(scopes))
            is DoN -> eval(n.e)
            is BlockN -> exec(n.body)
            BreakN -> throw BreakSignal
            ContinueN -> throw ContinueSignal
        }
    }

    private fun assign(n: SetN) {
        val v = eval(n.value)
        if (n.targets.size == 1) { store(n.targets[0], v); return }
        val items = v as? List<*> ?: fail("Tidak bisa membongkar nilai non-list ke ${n.targets.size} variabel")
        if (items.size != n.targets.size) fail("Jumlah nilai (${items.size}) tidak cocok dengan jumlah variabel (${n.targets.size})")
        n.targets.forEachIndexed { i, t -> store(t, items[i]) }
    }

    private fun store(t: Expr, v: Any?) {
        when (t) {
            is NameE -> scopes.last()[t.n] = v
            is AttrE -> {
                val o = eval(t.o)
                if (o is Namespace) o.map[t.name] = v else fail("Atribut hanya bisa diisi pada namespace()")
            }
            else -> fail("Target set tidak valid")
        }
    }

    private fun execFor(n: ForN) {
        val src = eval(n.iter)
        var items: List<Any?> = when (src) {
            is List<*> -> src
            is Map<*, *> -> src.keys.toList()
            is String -> src.map { it.toString() }
            Undef -> emptyList()
            else -> fail("Tidak bisa melakukan perulangan pada ${pyRepr(src)}")
        }
        if (n.cond != null) {
            val tmp = HashMap<String, Any?>()
            scopes.add(tmp)
            try { items = items.filter { assignTargets(tmp, n.targets, it); truthy(eval(n.cond)) } }
            finally { scopes.removeAt(scopes.size - 1) }
        }
        if (items.isEmpty()) { exec(n.orelse); return }
        val scope = HashMap<String, Any?>()
        scopes.add(scope)
        try {
            val len = items.size
            for ((i, item) in items.withIndex()) {
                step()
                scope.clear()   // set di dalam for hanya berlaku pada satu iterasi (seperti Jinja)
                assignTargets(scope, n.targets, item)
                scope["loop"] = linkedMapOf<String, Any?>(
                    "index" to (i + 1).toLong(), "index0" to i.toLong(),
                    "revindex" to (len - i).toLong(), "revindex0" to (len - i - 1).toLong(),
                    "first" to (i == 0), "last" to (i == len - 1), "length" to len.toLong(),
                    "previtem" to (if (i > 0) items[i - 1] else Undef),
                    "nextitem" to (if (i < len - 1) items[i + 1] else Undef),
                    "depth" to 1L, "depth0" to 0L,
                )
                try { exec(n.body) } catch (e: ContinueSignal) { } catch (e: BreakSignal) { break }
            }
        } finally { scopes.removeAt(scopes.size - 1) }
    }

    private fun assignTargets(scope: MutableMap<String, Any?>, targets: List<String>, item: Any?) {
        if (targets.size == 1) { scope[targets[0]] = item; return }
        val parts: List<Any?> = when (item) {
            is List<*> -> item
            is Map<*, *> -> fail("Tidak bisa membongkar dict ke ${targets.size} variabel")
            else -> fail("Tidak bisa membongkar ${pyRepr(item)} ke ${targets.size} variabel")
        }
        if (parts.size != targets.size) fail("Jumlah nilai (${parts.size}) tidak cocok dengan variabel for (${targets.size})")
        targets.forEachIndexed { i, t -> scope[t] = parts[i] }
    }

    // ---------------------------------------------------------- ekspresi

    fun eval(e: Expr): Any? {
        step()
        return when (e) {
            is Const -> e.v
            is NameE -> lookup(e.n)
            is ListE -> e.items.map { eval(it) }
            is DictE -> LinkedHashMap<String, Any?>().also { m -> for ((k, v) in e.items) m[pyStr(eval(k))] = eval(v) }
            is AttrE -> getAttr(eval(e.o), e.name)
            is IdxE -> getItem(eval(e.o), eval(e.i))
            is SliceE -> slice(eval(e.o), e.a?.let { eval(it) }, e.b?.let { eval(it) }, e.c?.let { eval(it) })
            is CallE -> call(eval(e.f), e.args.map { eval(it) }, evalKw(e.kw), e.f)
            is FilterE -> filter(e.name, eval(e.o), e.args.map { eval(it) }, evalKw(e.kw))
            is TestE -> { val r = test(e.name, eval(e.o), e.args.map { eval(it) }); if (e.neg) !r else r }
            is UnE -> {
                val v = eval(e.e)
                when (e.op) {
                    "not" -> !truthy(v)
                    "-" -> if (isIntV(v) || v is Boolean) -numL(v) else -numD(v)
                    else -> if (isIntV(v) || v is Boolean) numL(v) else numD(v)
                }
            }
            is BinE -> binary(e.op, eval(e.l), eval(e.r))
            is BoolE -> { val l = eval(e.l); if (e.isAnd) (if (truthy(l)) eval(e.r) else l) else (if (truthy(l)) l else eval(e.r)) }
            is CmpE -> {
                var left = eval(e.first)
                var ok = true
                for ((op, re) in e.ops) {
                    val right = eval(re)
                    val r = when (op) {
                        "==" -> pyEq(left, right)
                        "!=" -> !pyEq(left, right)
                        "<" -> pyCmp(left, right) < 0
                        ">" -> pyCmp(left, right) > 0
                        "<=" -> pyCmp(left, right) <= 0
                        ">=" -> pyCmp(left, right) >= 0
                        "in" -> contains(right, left)
                        else -> !contains(right, left)
                    }
                    if (!r) { ok = false; break }
                    left = right
                }
                ok
            }
            is CondE -> if (truthy(eval(e.c))) eval(e.t) else (e.f?.let { eval(it) } ?: Undef)
        }
    }

    private fun evalKw(kw: List<Pair<String, Expr>>): Map<String, Any?> {
        if (kw.isEmpty()) return emptyMap()
        val m = LinkedHashMap<String, Any?>()
        for ((k, v) in kw) m[k] = eval(v)
        return m
    }

    private fun binary(op: String, a: Any?, b: Any?): Any? {
        when (op) {
            "~" -> return pyStr(a) + pyStr(b)
            "+" -> {
                if (a is String && b is String) return a + b
                if (a is List<*> && b is List<*>) return a + b
            }
            "*" -> {
                if (a is String && isIntV(b)) return a.repeat(maxOf(0L, numL(b)).coerceAtMost(100000L).toInt())
                if (isIntV(a) && b is String) return b.repeat(maxOf(0L, numL(a)).coerceAtMost(100000L).toInt())
            }
            "%" -> if (a is String) return pyFormat(a, b)
        }
        if (!numLike(a) || !numLike(b)) fail("Operasi '$op' tidak berlaku untuk ${pyRepr(a)} dan ${pyRepr(b)}")
        val ints = (isIntV(a) || a is Boolean) && (isIntV(b) || b is Boolean)
        return when (op) {
            "+" -> if (ints) numL(a) + numL(b) else numD(a) + numD(b)
            "-" -> if (ints) numL(a) - numL(b) else numD(a) - numD(b)
            "*" -> if (ints) numL(a) * numL(b) else numD(a) * numD(b)
            "/" -> { if (numD(b) == 0.0) fail("Pembagian dengan nol"); numD(a) / numD(b) }
            "//" -> if (ints) { if (numL(b) == 0L) fail("Pembagian dengan nol"); Math.floorDiv(numL(a), numL(b)) }
                    else { if (numD(b) == 0.0) fail("Pembagian dengan nol"); Math.floor(numD(a) / numD(b)) }
            "%" -> if (ints) { if (numL(b) == 0L) fail("Modulo dengan nol"); Math.floorMod(numL(a), numL(b)) }
                   else { val d = numD(b); if (d == 0.0) fail("Modulo dengan nol"); numD(a) - d * Math.floor(numD(a) / d) }
            "**" -> if (ints && numL(b) >= 0) Math.pow(numD(a), numD(b)).toLong() else Math.pow(numD(a), numD(b))
            else -> fail("Operator tidak dikenal: $op")
        }
    }

    private fun pyFormat(fmt: String, arg: Any?): String {
        val args = if (arg is List<*>) arg else listOf(arg)
        var i = 0
        return Regex("%[sdr%]").replace(fmt) { m ->
            when (m.value) {
                "%%" -> "%"
                "%d" -> numL(args.getOrElse(i++) { fail("Argumen format kurang") }).toString()
                "%r" -> pyRepr(args.getOrElse(i++) { fail("Argumen format kurang") })
                else -> pyStr(args.getOrElse(i++) { fail("Argumen format kurang") })
            }
        }
    }

    private fun getAttr(o: Any?, name: String): Any? = when (o) {
        is Map<*, *> -> if (o.containsKey(name)) o[name] else mapMethod(o, name) ?: Undef
        is Namespace -> if (o.map.containsKey(name)) o.map[name] else Undef
        is String -> strMethod(o, name) ?: Undef
        is List<*> -> listMethod(o, name) ?: Undef
        Undef -> fail("'$name' diakses pada variabel yang tidak terdefinisi")
        null -> fail("'$name' diakses pada None")
        else -> Undef
    }

    private fun getItem(o: Any?, k: Any?): Any? = when (o) {
        is Map<*, *> -> if (o.containsKey(k)) o[k] else if (o.containsKey(pyStr(k))) o[pyStr(k)] else Undef
        is Namespace -> o.map[pyStr(k)] ?: Undef
        is List<*> -> {
            if (!isIntV(k)) fail("Indeks list harus bilangan bulat, bukan ${pyRepr(k)}")
            val i = numL(k).let { if (it < 0) it + o.size else it }
            if (i < 0 || i >= o.size) Undef else o[i.toInt()]
        }
        is String -> {
            if (!isIntV(k)) fail("Indeks string harus bilangan bulat")
            val i = numL(k).let { if (it < 0) it + o.length else it }
            if (i < 0 || i >= o.length) Undef else o[i.toInt()].toString()
        }
        Undef -> fail("Indeks diakses pada variabel yang tidak terdefinisi")
        null -> fail("Indeks diakses pada None")
        else -> Undef
    }

    private fun slice(o: Any?, a: Any?, b: Any?, c: Any?): Any? {
        val len: Int
        val get: (Int) -> Any?
        when (o) {
            is List<*> -> { len = o.size; get = { o[it] } }
            is String -> { len = o.length; get = { o[it].toString() } }
            Undef -> return Undef
            else -> fail("Tidak bisa mengiris ${pyRepr(o)}")
        }
        val step = if (c == null || c == Undef) 1 else numL(c).toInt()
        if (step == 0) fail("Langkah slice tidak boleh 0")
        fun norm(v: Any?, def: Int, lo: Int, hi: Int): Int {
            if (v == null || v == Undef) return def
            var x = numL(v).coerceIn(-1_000_000_000L, 1_000_000_000L).toInt()
            if (x < 0) x += len
            return x.coerceIn(lo, hi)
        }
        val idx = ArrayList<Int>()
        if (step > 0) {
            var i = norm(a, 0, 0, len); val e = norm(b, len, 0, len)
            while (i < e) { idx += i; i += step }
        } else {
            var i = norm(a, len - 1, -1, len - 1); val e = norm(b, -1, -1, len - 1)
            while (i > e) { idx += i; i += step }
        }
        return if (o is String) idx.joinToString("") { get(it) as String } else idx.map { get(it) }
    }

    // ---------------------------------------------------------- panggilan

    private fun call(f: Any?, args: List<Any?>, kw: Map<String, Any?>, node: Expr): Any? = when (f) {
        is Builtin -> f.fn(args, kw)
        is Macro -> callMacro(f, args, kw)
        Undef -> fail("Memanggil variabel yang tidak terdefinisi${(node as? NameE)?.let { " '${it.n}'" } ?: ""}")
        else -> fail("Nilai tidak bisa dipanggil: ${pyRepr(f)}")
    }

    private fun callMacro(m: Macro, args: List<Any?>, kw: Map<String, Any?>): String {
        if (depth >= JinjaTemplate.MAX_MACRO_DEPTH) fail("Macro '${m.name}' bersarang terlalu dalam.")
        if (args.size > m.params.size) fail("Macro '${m.name}' menerima maksimal ${m.params.size} argumen.")
        val local = HashMap<String, Any?>()
        val savedScopes = scopes
        val newScopes = ArrayList<MutableMap<String, Any?>>(m.closure)
        newScopes.add(local)
        scopes = newScopes
        depth++
        val savedOut = StringBuilder(out); out.setLength(0)
        var result = ""
        try {
            m.params.forEachIndexed { i, (name, def) ->
                local[name] = when {
                    i < args.size -> args[i]
                    kw.containsKey(name) -> kw[name]
                    def != null -> eval(def)
                    else -> Undef
                }
            }
            kw.keys.firstOrNull { k -> m.params.none { it.first == k } }?.let { fail("Macro '${m.name}' tidak punya parameter '$it'.") }
            exec(m.body)
            result = out.toString()
        } finally {
            depth--
            scopes = savedScopes
            out.setLength(0); out.append(savedOut)
        }
        return result
    }

    private fun range(a: List<Any?>): List<Long> {
        val (s, e, st) = when (a.size) {
            1 -> Triple(0L, numL(a[0]), 1L)
            2 -> Triple(numL(a[0]), numL(a[1]), 1L)
            3 -> Triple(numL(a[0]), numL(a[1]), numL(a[2]))
            else -> fail("range() butuh 1 sampai 3 argumen")
        }
        if (st == 0L) fail("Langkah range() tidak boleh 0")
        val out = ArrayList<Long>()
        var i = s
        while ((st > 0 && i < e) || (st < 0 && i > e)) {
            out += i; i += st
            if (out.size > 100_000) fail("range() terlalu besar")
        }
        return out
    }

    private fun p(n: Int, w: Int, pad: Char = '0') = n.toString().padStart(w, pad)

    private fun strftime(fmt: String, t: LocalDateTime): String {
        val months = listOf("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December")
        val days = listOf("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
        val sb = StringBuilder()
        var i = 0
        while (i < fmt.length) {
            val c = fmt[i]
            if (c != '%' || i + 1 >= fmt.length) { sb.append(c); i++; continue }
            val f = fmt[i + 1]; i += 2
            when (f) {
                'Y' -> sb.append(t.year); 'y' -> sb.append(p(t.year % 100,2))
                'm' -> sb.append(p(t.monthValue,2)); 'd' -> sb.append(p(t.dayOfMonth,2))
                'e' -> sb.append(p(t.dayOfMonth, 2, ' '))
                'H' -> sb.append(p(t.hour,2)); 'M' -> sb.append(p(t.minute,2)); 'S' -> sb.append(p(t.second,2))
                'I' -> sb.append(p(if (t.hour % 12 == 0) 12 else t.hour % 12, 2))
                'p' -> sb.append(if (t.hour < 12) "AM" else "PM")
                'B' -> sb.append(months[t.monthValue - 1]); 'b' -> sb.append(months[t.monthValue - 1].take(3))
                'A' -> sb.append(days[t.dayOfWeek.value - 1]); 'a' -> sb.append(days[t.dayOfWeek.value - 1].take(3))
                'j' -> sb.append(p(t.dayOfYear, 3))
                '%' -> sb.append('%')
                else -> sb.append('%').append(f)
            }
        }
        return sb.toString()
    }

    // ---------------------------------------------------------- metode objek (gaya Python)

    private fun bound(name: String, fn: (List<Any?>, Map<String, Any?>) -> Any?) = Builtin(name, fn)
    private fun argS(a: List<Any?>, i: Int): String? = a.getOrNull(i)?.let { if (it == null) null else pyStr(it) }

    private fun strMethod(s: String, name: String): Builtin? = when (name) {
        "strip" -> bound(name) { a, _ -> val c = argS(a, 0); if (c == null) s.trim() else s.trim { it in c } }
        "lstrip" -> bound(name) { a, _ -> val c = argS(a, 0); if (c == null) s.trimStart() else s.trimStart { it in c } }
        "rstrip" -> bound(name) { a, _ -> val c = argS(a, 0); if (c == null) s.trimEnd() else s.trimEnd { it in c } }
        "upper" -> bound(name) { _, _ -> s.uppercase() }
        "lower" -> bound(name) { _, _ -> s.lowercase() }
        "title" -> bound(name) { _, _ -> titleCase(s) }
        "capitalize" -> bound(name) { _, _ -> s.lowercase().replaceFirstChar { it.uppercase() } }
        "startswith" -> bound(name) { a, _ ->
            val p = a.getOrNull(0)
            if (p is List<*>) p.any { s.startsWith(pyStr(it)) } else s.startsWith(pyStr(p))
        }
        "endswith" -> bound(name) { a, _ ->
            val p = a.getOrNull(0)
            if (p is List<*>) p.any { s.endsWith(pyStr(it)) } else s.endsWith(pyStr(p))
        }
        "split" -> bound(name) { a, kw -> pySplit(s, a.getOrNull(0) ?: kw["sep"], (a.getOrNull(1) ?: kw["maxsplit"])?.let { numL(it).toInt() } ?: -1) }
        "rsplit" -> bound(name) { a, kw ->
            val sep = a.getOrNull(0) ?: kw["sep"]
            val mx = (a.getOrNull(1) ?: kw["maxsplit"])?.let { numL(it).toInt() } ?: -1
            if (mx < 0 || sep == null) pySplit(s, sep, -1) else {
                val sp = pyStr(sep)
                val parts = ArrayList<String>(); var rest = s
                while (parts.size < mx) { val i = rest.lastIndexOf(sp); if (i < 0) break; parts.add(0, rest.substring(i + sp.length)); rest = rest.substring(0, i) }
                parts.add(0, rest); parts
            }
        }
        "splitlines" -> bound(name) { _, _ -> if (s.isEmpty()) emptyList<String>() else s.split(Regex("\r\n|\n|\r")).let { if (it.last().isEmpty()) it.dropLast(1) else it } }
        "replace" -> bound(name) { a, _ ->
            val old = pyStr(a.getOrNull(0)); val new = pyStr(a.getOrNull(1))
            val cnt = a.getOrNull(2)?.let { numL(it).toInt() } ?: -1
            if (cnt < 0) s.replace(old, new) else replaceN(s, old, new, cnt)
        }
        "find" -> bound(name) { a, _ -> s.indexOf(pyStr(a.getOrNull(0))).toLong() }
        "count" -> bound(name) { a, _ -> val sub = pyStr(a.getOrNull(0)); if (sub.isEmpty()) (s.length + 1).toLong() else countNonOverlap(s, sub) }
        "join" -> bound(name) { a, _ -> (a.getOrNull(0) as? List<*> ?: fail("join() butuh list")).joinToString(s) { pyStr(it) } }
        "isdigit" -> bound(name) { _, _ -> s.isNotEmpty() && s.all { it.isDigit() } }
        "isalpha" -> bound(name) { _, _ -> s.isNotEmpty() && s.all { it.isLetter() } }
        "isspace" -> bound(name) { _, _ -> s.isNotEmpty() && s.all { it.isWhitespace() } }
        "zfill" -> bound(name) { a, _ -> s.padStart(numL(a.getOrNull(0)).toInt(), '0') }
        "format" -> bound(name) { a, kw ->
            var i = 0
            Regex("\\{(\\w*)\\}").replace(s) { m ->
                val key = m.groupValues[1]
                pyStr(when { key.isEmpty() -> a.getOrElse(i++) { Undef }; key.all { it.isDigit() } -> a.getOrElse(key.toInt()) { Undef }; else -> kw[key] ?: Undef })
            }
        }
        else -> null
    }

    private fun countNonOverlap(s: String, sub: String): Long {
        var c = 0L; var i = 0
        while (true) { val j = s.indexOf(sub, i); if (j < 0) break; c++; i = j + sub.length }
        return c
    }

    private fun replaceN(s: String, old: String, new: String, n: Int): String {
        if (old.isEmpty()) return s
        val sb = StringBuilder(); var i = 0; var c = 0
        while (c < n) { val j = s.indexOf(old, i); if (j < 0) break; sb.append(s, i, j).append(new); i = j + old.length; c++ }
        return sb.append(s, i, s.length).toString()
    }

    private fun pySplit(s: String, sep: Any?, max: Int): List<String> {
        if (sep == null) {
            val t = s.trim()
            if (t.isEmpty()) return emptyList()
            return if (max < 0) t.split(Regex("\\s+")) else {
                val parts = ArrayList<String>(); var rest = t
                while (parts.size < max) {
                    val m = Regex("\\s+").find(rest) ?: break
                    parts += rest.substring(0, m.range.first); rest = rest.substring(m.range.last + 1)
                }
                parts += rest; parts
            }
        }
        val sp = pyStr(sep)
        if (sp.isEmpty()) fail("split(): separator kosong")
        return if (max < 0) s.split(sp) else s.split(sp, limit = max + 1)
    }

    private fun titleCase(s: String): String {
        val sb = StringBuilder(); var prevLetter = false
        for (c in s) { sb.append(if (c.isLetter()) (if (prevLetter) c.lowercaseChar() else c.uppercaseChar()) else c); prevLetter = c.isLetter() }
        return sb.toString()
    }

    private fun listMethod(l: List<*>, name: String): Builtin? = when (name) {
        "append" -> bound(name) { a, _ -> (l as? MutableList<Any?> ?: fail("List ini tidak bisa diubah")).add(a.getOrNull(0)); Undef }
        "extend" -> bound(name) { a, _ -> (l as? MutableList<Any?> ?: fail("List ini tidak bisa diubah")).addAll(a.getOrNull(0) as? List<*> ?: fail("extend() butuh list")); Undef }
        "pop" -> bound(name) { a, _ ->
            val ml = l as? MutableList<Any?> ?: fail("List ini tidak bisa diubah")
            if (ml.isEmpty()) fail("pop dari list kosong")
            val i = a.getOrNull(0)?.let { numL(it).toInt().let { x -> if (x < 0) x + ml.size else x } } ?: (ml.size - 1)
            if (i !in ml.indices) fail("Indeks pop di luar jangkauan")
            ml.removeAt(i)
        }
        "index" -> bound(name) { a, _ -> l.indexOfFirst { pyEq(it, a.getOrNull(0)) }.also { if (it < 0) fail("Nilai tidak ada di list") }.toLong() }
        "count" -> bound(name) { a, _ -> l.count { pyEq(it, a.getOrNull(0)) }.toLong() }
        else -> null
    }

    private fun mapMethod(m: Map<*, *>, name: String): Builtin? = when (name) {
        "items" -> bound(name) { _, _ -> m.entries.map { listOf(it.key, it.value) } }
        "keys" -> bound(name) { _, _ -> m.keys.toList() }
        "values" -> bound(name) { _, _ -> m.values.toList() }
        "get" -> bound(name) { a, _ -> val k = a.getOrNull(0); if (m.containsKey(k)) m[k] else (if (a.size > 1) a[1] else null) }
        "update" -> bound(name) { a, kw ->
            @Suppress("UNCHECKED_CAST") val mm = m as? MutableMap<String, Any?> ?: fail("Dict ini tidak bisa diubah")
            (a.getOrNull(0) as? Map<*, *>)?.forEach { (k, v) -> mm[pyStr(k)] = v }
            mm.putAll(kw); Undef
        }
        "pop" -> bound(name) { a, _ ->
            @Suppress("UNCHECKED_CAST") val mm = m as? MutableMap<String, Any?> ?: fail("Dict ini tidak bisa diubah")
            val k = pyStr(a.getOrNull(0))
            if (mm.containsKey(k)) mm.remove(k) else (if (a.size > 1) a[1] else fail("Kunci '$k' tidak ada"))
        }
        else -> null
    }

    // ---------------------------------------------------------- tes (is ...)

    private fun test(name: String, v: Any?, a: List<Any?>): Boolean = when (name) {
        "defined" -> v != Undef
        "undefined" -> v == Undef
        "none" -> v == null
        "string" -> v is String
        "number" -> isNum(v)
        "integer" -> isIntV(v)
        "float" -> v is Double || v is Float
        "boolean" -> v is Boolean
        "true" -> v == true
        "false" -> v == false
        "mapping" -> v is Map<*, *> || v is Namespace
        "iterable" -> v is List<*> || v is Map<*, *> || v is String
        "sequence" -> v is List<*> || v is String
        "callable" -> v is Builtin || v is Macro
        "odd" -> numL(v) % 2L != 0L
        "even" -> numL(v) % 2L == 0L
        "divisibleby" -> numL(v) % numL(a.getOrNull(0)) == 0L
        "eq", "equalto", "==" -> pyEq(v, a.getOrNull(0))
        "ne", "!=" -> !pyEq(v, a.getOrNull(0))
        "lt", "lessthan", "<" -> pyCmp(v, a.getOrNull(0)) < 0
        "le", "<=" -> pyCmp(v, a.getOrNull(0)) <= 0
        "gt", "greaterthan", ">" -> pyCmp(v, a.getOrNull(0)) > 0
        "ge", ">=" -> pyCmp(v, a.getOrNull(0)) >= 0
        "in" -> contains(a.getOrNull(0), v)
        "lower" -> v is String && v == v.lowercase()
        "upper" -> v is String && v == v.uppercase()
        "sameas" -> a.getOrNull(0).let { o -> if (v is List<*> || v is Map<*, *> || v is Namespace) v === o else v == o }
        else -> fail("Test Jinja tidak dikenal: '$name'")
    }

    // ---------------------------------------------------------- filter

    private fun seq(v: Any?, filterName: String): List<Any?> = when (v) {
        is List<*> -> v
        is String -> v.map { it.toString() }
        is Map<*, *> -> v.keys.toList()
        Undef -> emptyList()
        else -> fail("Filter '$filterName' butuh urutan, bukan ${pyRepr(v)}")
    }

    private fun attrOf(o: Any?, path: String): Any? {
        var cur = o
        for (part in path.split('.')) {
            cur = if (part.all { it.isDigit() } && part.isNotEmpty()) getItem(cur, part.toLong()) else getItem(cur, part)
            if (cur == Undef) return Undef
        }
        return cur
    }

    private fun filter(name: String, v: Any?, a: List<Any?>, kw: Map<String, Any?>): Any? {
        fun arg(i: Int, key: String): Any? = if (i < a.size) a[i] else kw[key]
        return when (name) {
            "default", "d" -> {
                val def = if (a.isNotEmpty() || kw.containsKey("default_value")) arg(0, "default_value") else ""
                val boolean = truthy(arg(1, "boolean"))
                if (v == Undef || (boolean && !truthy(v))) def else v
            }
            "length", "count" -> when (v) {
                is String -> v.length.toLong(); is List<*> -> v.size.toLong(); is Map<*, *> -> v.size.toLong()
                Undef -> 0L
                else -> fail("length: tipe tidak punya panjang")
            }
            "string" -> pyStr(v)
            "upper" -> pyStr(v).uppercase()
            "lower" -> pyStr(v).lowercase()
            "title" -> titleCase(pyStr(v))
            "capitalize" -> pyStr(v).lowercase().replaceFirstChar { it.uppercase() }
            "trim" -> { val c = arg(0, "chars")?.let { pyStr(it) }; val s = pyStr(v); if (c == null) s.trim() else s.trim { it in c } }
            "safe", "forceescape" -> if (name == "safe") v else htmlEscape(pyStr(v))
            "escape", "e" -> htmlEscape(pyStr(v))
            "int" -> {
                val def = arg(0, "default") ?: 0L
                when (v) {
                    is Long -> v; is Int -> v.toLong(); is Double -> v.toLong(); is Boolean -> if (v) 1L else 0L
                    is String -> v.trim().toLongOrNull() ?: v.trim().toDoubleOrNull()?.toLong() ?: def
                    else -> def
                }
            }
            "float" -> {
                val def = arg(0, "default") ?: 0.0
                when (v) {
                    is Number -> v.toDouble(); is Boolean -> if (v) 1.0 else 0.0
                    is String -> v.trim().toDoubleOrNull() ?: def
                    else -> def
                }
            }
            "abs" -> if (isIntV(v)) Math.abs(numL(v)) else Math.abs(numD(v))
            "round" -> {
                val prec = arg(0, "precision")?.let { numL(it).toInt() } ?: 0
                val method = arg(1, "method")?.let { pyStr(it) } ?: "common"
                val bd = BigDecimal(numD(v))
                val r = when (method) {
                    "ceil" -> bd.setScale(prec, java.math.RoundingMode.CEILING)
                    "floor" -> bd.setScale(prec, java.math.RoundingMode.FLOOR)
                    "half_up" -> bd.setScale(prec, java.math.RoundingMode.HALF_UP)
                    else -> bd.setScale(prec, java.math.RoundingMode.HALF_EVEN)
                }
                r.toDouble()
            }
            "list" -> ArrayList(seq(v, name))
            "first" -> seq(v, name).firstOrNull() ?: Undef
            "last" -> seq(v, name).lastOrNull() ?: Undef
            "reverse" -> if (v is String) v.reversed() else seq(v, name).reversed()
            "join" -> {
                val sep = arg(0, "d")?.let { pyStr(it) } ?: ""
                val at = arg(1, "attribute")?.let { pyStr(it) }
                seq(v, name).joinToString(sep) { pyStr(if (at != null) attrOf(it, at) else it) }
            }
            "sum" -> {
                val at = arg(0, "attribute")?.let { pyStr(it) }
                var acc: Any? = arg(1, "start") ?: 0L
                for (x in seq(v, name)) acc = binary("+", acc, if (at != null) attrOf(x, at) else x)
                acc
            }
            "min", "max" -> {
                val l = seq(v, name)
                val at = arg(1, "attribute")?.let { pyStr(it) }
                val key: (Any?) -> Any? = { if (at != null) attrOf(it, at) else it }
                if (l.isEmpty()) Undef else if (name == "min") l.minWithOrNull { x, y -> pyCmp(key(x), key(y)) } else l.maxWithOrNull { x, y -> pyCmp(key(x), key(y)) }
            }
            "sort" -> {
                val rev = truthy(arg(0, "reverse"))
                val at = arg(2, "attribute")?.let { pyStr(it) }
                val l = seq(v, name).sortedWith { x, y -> pyCmp(if (at != null) attrOf(x, at) else x, if (at != null) attrOf(y, at) else y) }
                if (rev) l.reversed() else l
            }
            "unique" -> { val out = ArrayList<Any?>(); for (x in seq(v, name)) if (out.none { pyEq(it, x) }) out += x; out }
            "replace" -> {
                val old = pyStr(arg(0, "old")); val new = pyStr(arg(1, "new"))
                val cnt = arg(2, "count")?.let { numL(it).toInt() } ?: -1
                if (cnt < 0) pyStr(v).replace(old, new) else replaceN(pyStr(v), old, new, cnt)
            }
            "indent" -> {
                val w = arg(0, "width").let { if (it is String) it else " ".repeat((it?.let { x -> numL(x).toInt() } ?: 4)) }
                val first = truthy(arg(1, "first"))
                pyStr(v).split("\n").mapIndexed { i, line -> if (line.isEmpty() || (i == 0 && !first)) line else w + line }.joinToString("\n")
            }
            "truncate" -> {
                val len = arg(0, "length")?.let { numL(it).toInt() } ?: 255
                val killwords = truthy(arg(1, "killwords"))
                val end = arg(2, "end")?.let { pyStr(it) } ?: "..."
                val s = pyStr(v)
                val leeway = arg(3, "leeway")?.let { numL(it).toInt() } ?: 5
                if (s.length <= len + leeway) s else if (killwords) s.substring(0, maxOf(0, len - end.length)) + end
                else s.substring(0, maxOf(0, len - end.length)).substringBeforeLast(' ', s.substring(0, maxOf(0, len - end.length))) + end
            }
            "tojson" -> {
                val ind = (kw["indent"] ?: a.getOrNull(0))?.let { numL(it).toInt() }
                JinjaTemplate.toJson(v, ind)
            }
            "format" -> pyFormat(pyStr(v), a)
            "attr" -> getItem(v, pyStr(arg(0, "name"))).let { if (it == Undef && v is Map<*, *>) getAttr(v, pyStr(arg(0, "name"))) else it }
            "items" -> (v as? Map<*, *>)?.entries?.map { listOf(it.key, it.value) } ?: emptyList<Any?>()
            "map" -> {
                val l = seq(v, name)
                val at = kw["attribute"]?.let { pyStr(it) }
                if (at != null) l.map { x -> attrOf(x, at).let { r -> if (r == Undef && kw.containsKey("default")) kw["default"] else r } }
                else { val fn = pyStr(a.getOrNull(0)); l.map { filter(fn, it, a.drop(1), kw) } }
            }
            "select", "reject" -> {
                val l = seq(v, name)
                val want = name == "select"
                if (a.isEmpty()) l.filter { truthy(it) == want } else { val t = pyStr(a[0]); l.filter { test(t, it, a.drop(1)) == want } }
            }
            "selectattr", "rejectattr" -> {
                val l = seq(v, name)
                val want = name == "selectattr"
                val at = pyStr(a.getOrNull(0))
                if (a.size < 2) l.filter { truthy(attrOf(it, at)) == want }
                else { val t = pyStr(a[1]); l.filter { test(t, attrOf(it, at), a.drop(2)) == want } }
            }
            "dictsort" -> (v as? Map<*, *> ?: fail("dictsort butuh dict")).entries.sortedWith { x, y -> pyCmp(x.key, y.key) }.map { listOf(it.key, it.value) }
            "wordcount" -> pyStr(v).split(Regex("\\s+")).count { it.isNotEmpty() }.toLong()
            "batch" -> {
                val n = numL(arg(0, "linecount")).toInt().coerceAtLeast(1)
                seq(v, name).chunked(n)
            }
            else -> fail("Filter Jinja tidak dikenal: '$name'")
        }
    }

    private fun htmlEscape(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&#34;").replace("'", "&#39;")
}
