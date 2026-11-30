package com.neuron.engine

import com.neuron.model.ChatParams
import com.neuron.model.Gbnf
import com.neuron.model.ToolDef
import kotlinx.coroutines.flow.toList
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/** Definisi tool gaya OpenAI (`{"type":"function","function":{name,description,parameters}}`). */
data class OpenAiTool(
    val name: String,
    val description: String = "",
    /** JSON Schema parameter (objek) sebagai teks JSON. */
    val parametersJson: String = EMPTY_OBJECT_SCHEMA,
) {
    companion object {
        const val EMPTY_OBJECT_SCHEMA = """{"type":"object","properties":{}}"""
        /** Tool dari features/features.json dipakai apa adanya. */
        fun from(d: ToolDef) = OpenAiTool(d.name, d.description, d.parametersJsonSchema.ifBlank { EMPTY_OBJECT_SCHEMA })
    }
}

/** `tool_choice` OpenAI. */
sealed class ToolChoice {
    /** Model boleh memanggil tool atau menjawab biasa (bergantung kepatuhan model; keluaran tidak dipaksa). */
    object Auto : ToolChoice()
    /** Tool dimatikan: model menjawab teks biasa. */
    object None : ToolChoice()
    /** Model WAJIB memanggil tepat satu tool (atau beberapa bila parallel); keluaran dipaksa lewat grammar. */
    object Required : ToolChoice()
    /** Model WAJIB memanggil tool bernama [name]; keluaran dipaksa lewat grammar. */
    data class Named(val name: String) : ToolChoice()
}

/** Hasil satu giliran: teks dan/atau panggilan alat. [finishReason] = "stop" atau "tool_calls". */
data class ChatCompletion(val content: String?, val toolCalls: List<ToolCall>, val finishReason: String)

fun randomCallId(): String = "call_" + java.util.UUID.randomUUID().toString().replace("-", "").take(24)

/**
 * Tool calling berformat OpenAI (`tools` / `tool_choice` / `tool_calls` / pesan role "tool") di atas model GGUF apa pun.
 * Model tetap diminta membalas `<tool_call>{...}</tool_call>` (sama dengan [ToolEngine]); lapisan ini menerjemahkan
 * dari/ke format OpenAI dan, untuk `required`/tool tertentu, MEMAKSA keluaran valid lewat grammar GBNF yang dibangun
 * dari JSON Schema tiap tool (nama tool dan argumen dijamin sah secara sintaks JSON dan sesuai skema yang didukung).
 */
object OpenAiTools {
    const val TAG = "<tool_call>"
    const val END = "</tool_call>"
    private val NAME = Regex("^[A-Za-z0-9_-]{1,64}$")
    private val ROLES = setOf("system", "user", "assistant", "tool")

    private fun bad(msg: String): Nothing = throw IllegalArgumentException(msg)

    /** `tools` OpenAI (array JSON) -> daftar tool. Teks kosong = tanpa tool. */
    fun parseTools(json: String): List<OpenAiTool> {
        if (json.isBlank()) return emptyList()
        val arr = (try { Json.parseToJsonElement(json) } catch (e: Exception) { null }) as? JsonArray
            ?: bad("tools harus berupa array JSON.")
        val seen = HashSet<String>()
        return arr.mapIndexed { i, el ->
            val o = el as? JsonObject ?: bad("tools[$i] harus berupa objek.")
            val type = (o["type"] as? JsonPrimitive)?.contentOrNull
            if (type != null && type != "function") bad("tools[$i].type harus \"function\".")
            val f = (o["function"] as? JsonObject) ?: o   // longgar: bentuk datar {name, parameters} ikut diterima
            val name = (f["name"] as? JsonPrimitive)?.contentOrNull ?: bad("tools[$i].function.name wajib ada.")
            if (!NAME.matches(name)) bad("Nama tool '$name' tidak valid (huruf, angka, _ dan -, maksimal 64 karakter).")
            if (!seen.add(name)) bad("Nama tool ganda: $name")
            val params = f["parameters"]
            if (params != null && params !is JsonNull && params !is JsonObject) bad("tools[$i].function.parameters harus objek JSON Schema.")
            OpenAiTool(
                name,
                (f["description"] as? JsonPrimitive)?.contentOrNull.orEmpty(),
                if (params is JsonObject) params.toString() else OpenAiTool.EMPTY_OBJECT_SCHEMA,
            )
        }
    }

    /** `tool_choice`: "auto" | "none" | "required" | {"type":"function","function":{"name":...}} (JSON atau kata polos). */
    fun parseToolChoice(raw: String?, tools: List<OpenAiTool>): ToolChoice {
        val t = raw?.trim().orEmpty()
        if (t.isEmpty() || t == "null") return ToolChoice.Auto
        val el: JsonElement = try { Json.parseToJsonElement(t) } catch (e: Exception) { JsonPrimitive(t) }
        if (el is JsonPrimitive) return when (el.content) {
            "auto" -> ToolChoice.Auto
            "none" -> ToolChoice.None
            "required" -> ToolChoice.Required
            else -> bad("tool_choice tidak dikenal: ${el.content}")
        }
        val o = el as? JsonObject ?: bad("tool_choice harus string atau objek.")
        val name = ((o["function"] as? JsonObject)?.get("name") as? JsonPrimitive)?.contentOrNull
            ?: bad("tool_choice objek harus berisi function.name.")
        if (tools.none { it.name == name }) bad("tool_choice merujuk tool '$name' yang tidak ada di tools.")
        return ToolChoice.Named(name)
    }

    private fun contentText(c: JsonElement?): String = when (c) {
        null, is JsonNull -> ""
        is JsonPrimitive -> c.content
        is JsonArray -> c.joinToString("") { part -> ((part as? JsonObject)?.get("text") as? JsonPrimitive)?.contentOrNull.orEmpty() }
        else -> c.toString()
    }

    /** `messages` OpenAI (termasuk assistant.tool_calls dan role "tool") -> [ChatMessage]. */
    fun parseMessages(json: String): List<ChatMessage> {
        val arr = (try { Json.parseToJsonElement(json) } catch (e: Exception) { null }) as? JsonArray
            ?: bad("messages harus berupa array JSON.")
        return arr.mapIndexed { i, el ->
            val o = el as? JsonObject ?: bad("messages[$i] harus berupa objek.")
            val role = (o["role"] as? JsonPrimitive)?.contentOrNull ?: bad("messages[$i].role wajib ada.")
            if (role !in ROLES) bad("messages[$i].role tidak dikenal: $role")
            val calls = (o["tool_calls"] as? JsonArray)?.mapIndexed { j, c ->
                val co = c as? JsonObject ?: bad("messages[$i].tool_calls[$j] harus berupa objek.")
                val fn = co["function"] as? JsonObject ?: bad("messages[$i].tool_calls[$j].function wajib ada.")
                val name = (fn["name"] as? JsonPrimitive)?.contentOrNull ?: bad("messages[$i].tool_calls[$j].function.name wajib ada.")
                val args = fn["arguments"]
                val argStr = when {
                    args == null || args is JsonNull -> "{}"
                    args is JsonPrimitive -> args.content
                    else -> args.toString()
                }
                ToolCall((co["id"] as? JsonPrimitive)?.contentOrNull ?: "call_${i}_$j", name, argStr)
            }.orEmpty()
            ChatMessage(role, contentText(o["content"]), toolCalls = calls, toolCallId = (o["tool_call_id"] as? JsonPrimitive)?.contentOrNull)
        }
    }

    private fun callJson(c: ToolCall): String {
        val args: JsonElement = try { Json.parseToJsonElement(c.argumentsJson) } catch (e: Exception) { JsonPrimitive(c.argumentsJson) }
        return buildJsonObject { put("name", c.name); put("arguments", args) }.toString()
    }

    /** Terjemahkan riwayat gaya OpenAI ke pesan biasa yang dipahami template chat model mana pun. */
    fun toPromptMessages(messages: List<ChatMessage>): List<ChatMessage> = messages.map { m ->
        when {
            m.role == "assistant" && m.toolCalls.isNotEmpty() -> {
                val calls = m.toolCalls.joinToString("\n") { "$TAG${callJson(it)}$END" }
                ChatMessage("assistant", if (m.content.isBlank()) calls else m.content.trimEnd() + "\n" + calls)
            }
            m.role == "tool" -> ChatMessage("user", "<tool_response>\n${m.content.take(4000)}\n</tool_response>")
            else -> m
        }
    }

    /** Instruksi sistem yang ditambahkan ke system prompt saat tools aktif. */
    fun prompt(tools: List<OpenAiTool>, choice: ToolChoice, parallel: Boolean): String = buildString {
        append("You can call tools. Available tools:\n")
        tools.forEach { append("- ${it.name}: ${it.description}\n  parameters (JSON schema): ${it.parametersJson}\n") }
        append("To call a tool, reply with ONLY this and nothing else: $TAG{\"name\": \"<tool name>\", \"arguments\": {...}}$END\n")
        if (parallel) append("To call several tools at once, emit one $TAG...$END block per call.\n")
        when (choice) {
            is ToolChoice.Required -> append("You MUST call a tool now.\n")
            is ToolChoice.Named -> append("You MUST call the tool '${choice.name}' now.\n")
            else -> {}
        }
        append("The result will come back in a <tool_response> message; then answer the user. If no tool is needed, just answer normally.")
    }

    /**
     * Grammar GBNF yang HANYA mengizinkan `<tool_call>{"name":"<salah satu tool>","arguments":<sesuai skema tool>}</tool_call>`
     * (satu panggilan, atau beberapa bila [parallel]). Dipakai untuk tool_choice `required` / tool tertentu.
     */
    fun grammar(tools: List<OpenAiTool>, parallel: Boolean): String {
        require(tools.isNotEmpty()) { "Tidak ada tool untuk dibuatkan grammar." }
        val rules = StringBuilder()
        val alts = ArrayList<String>()
        tools.forEachIndexed { i, t ->
            val r = Gbnf.fromSchema(t.parametersJson, prefix = "t${i}x")
            rules.append(r.rules)
            alts += "\"{\" ws ${Gbnf.lit("\"name\"")} ws \":\" ws ${Gbnf.lit("\"${t.name}\"")} ws \",\" ws " +
                "${Gbnf.lit("\"arguments\"")} ws \":\" ws ${r.root} \"}\" ws"
        }
        return buildString {
            append(if (parallel) "root ::= call (ws call)*\n" else "root ::= call\n")
            append("call ::= ${Gbnf.lit(TAG)} ws callobj ws ${Gbnf.lit(END)}\n")
            append("callobj ::= ${alts.indices.joinToString(" | ") { "callobj$it" }}\n")
            alts.forEachIndexed { i, a -> append("callobj$i ::= $a\n") }
            append(rules)
            append(Gbnf.WS_RULE)
        }
    }

    /** Akhir objek JSON yang dimulai di [start] (eksklusif), atau -1 bila belum lengkap. Sadar string/escape. */
    private fun objectEnd(s: String, start: Int): Int {
        if (start >= s.length || s[start] != '{') return -1
        var depth = 0; var inStr = false; var i = start
        while (i < s.length) {
            val c = s[i]
            if (inStr) {
                if (c == '\\') i++ else if (c == '"') inStr = false
            } else {
                when (c) {
                    '"' -> inStr = true
                    '{' -> depth++
                    '}' -> { depth--; if (depth == 0) return i + 1 }
                }
            }
            i++
        }
        return -1
    }

    private fun parseCall(body: String, tools: List<OpenAiTool>, newId: () -> String): ToolCall? {
        val o = (try { Json.parseToJsonElement(body) } catch (e: Exception) { null }) as? JsonObject ?: return null
        val name = (o["name"] as? JsonPrimitive)?.contentOrNull ?: return null
        if (tools.none { it.name == name }) return null
        val a = o["arguments"] ?: o["parameters"]
        val args: String = when {
            a == null || a is JsonNull -> "{}"
            a is JsonObject -> a.toString()
            a is JsonPrimitive -> {   // gaya OpenAI: arguments berupa string JSON
                val ok = try { Json.parseToJsonElement(a.content) is JsonObject } catch (e: Exception) { false }
                if (ok) a.content else return null
            }
            else -> return null
        }
        return ToolCall(newId(), name, args)
    }

    /**
     * Pisahkan keluaran model menjadi (teks sebelum panggilan, panggilan). Toleran: penutup `</tool_call>` boleh hilang
     * (stop sequence memotongnya). Tool tak dikenal / JSON rusak = bukan panggilan: seluruh teks dikembalikan sebagai konten.
     */
    fun parseOutput(text: String, tools: List<OpenAiTool>, newId: () -> String = ::randomCallId): Pair<String?, List<ToolCall>> {
        val first = text.indexOf(TAG)
        if (first < 0) return text to emptyList()
        val calls = ArrayList<ToolCall>()
        var pos = first
        while (true) {
            val t = text.indexOf(TAG, pos)
            if (t < 0) break
            var s = t + TAG.length
            while (s < text.length && text[s].isWhitespace()) s++
            val e = objectEnd(text, s)
            if (e < 0) break
            val call = parseCall(text.substring(s, e), tools, newId) ?: break
            calls += call
            pos = e
        }
        if (calls.isEmpty()) return text to emptyList()
        val before = text.substring(0, first).trim()
        return (if (before.isEmpty()) null else before) to calls
    }

    /** Bentuk respons `chat.completion` OpenAI (satu choice). */
    fun toJson(c: ChatCompletion, model: String = "", id: String = "chatcmpl-" + randomCallId().removePrefix("call_")): String = buildJsonObject {
        put("id", id)
        put("object", "chat.completion")
        put("model", model)
        putJsonArray("choices") {
            add(buildJsonObject {
                put("index", 0)
                putJsonObject("message") {
                    put("role", "assistant")
                    val text = c.content
                    if (text == null) put("content", JsonNull) else put("content", text)
                    if (c.toolCalls.isNotEmpty()) {
                        putJsonArray("tool_calls") {
                            c.toolCalls.forEach { tc ->
                                add(buildJsonObject {
                                    put("id", tc.id)
                                    put("type", "function")
                                    putJsonObject("function") { put("name", tc.name); put("arguments", tc.argumentsJson) }
                                })
                            }
                        }
                    }
                }
                put("finish_reason", c.finishReason)
            })
        }
    }.toString()
}

/**
 * Menjalankan satu giliran chat dengan tool calling OpenAI. TIDAK mengeksekusi tool: panggilan dikembalikan ke pemanggil
 * (semantik OpenAI), pemanggil menjalankannya lalu mengirim ulang riwayat dengan pesan role "tool". Untuk eksekusi
 * otomatis di aplikasi tetap pakai [ToolEngine].
 */
class OpenAiToolCalling(
    private val inner: InferenceEngine,
    private val newId: () -> String = ::randomCallId,
) {
    suspend fun complete(
        messages: List<ChatMessage>,
        params: ChatParams,
        tools: List<OpenAiTool>,
        choice: ToolChoice = ToolChoice.Auto,
        parallel: Boolean = false,
    ): ChatCompletion {
        val msgs = OpenAiTools.toPromptMessages(messages)
        if (tools.isEmpty() || choice is ToolChoice.None) {
            return ChatCompletion(inner.chat(msgs, params).toList().joinToString(""), emptyList(), "stop")
        }
        val active = if (choice is ToolChoice.Named) {
            tools.filter { it.name == choice.name }.ifEmpty { throw IllegalArgumentException("tool '${choice.name}' tidak ada di tools.") }
        } else tools
        val forced = choice is ToolChoice.Required || choice is ToolChoice.Named
        val p = params.copy(
            systemPrompt = params.systemPrompt + "\n\n" + OpenAiTools.prompt(active, choice, parallel),
            // Dipaksa: grammar tool menimpa grammar/jsonMode pengguna. Auto: grammar pengguna dibiarkan.
            grammar = if (forced) OpenAiTools.grammar(active, parallel) else params.grammar,
            stopSequences = if (parallel) params.stopSequences else params.stopSequences + OpenAiTools.END,
        )
        val text = inner.chat(msgs, p).toList().joinToString("")
        val (content, calls) = OpenAiTools.parseOutput(text, active, newId)
        return if (calls.isEmpty()) ChatCompletion(content, emptyList(), "stop") else ChatCompletion(content, calls, "tool_calls")
    }
}
