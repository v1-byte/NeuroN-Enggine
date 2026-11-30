package com.neuron.engine

import kotlinx.serialization.json.*

/**
 * Renderer prompt chat.
 * - [render]: cadangan ChatML sederhana.
 * - [compile] + [renderJinja]: template Jinja bebas (`chat_template` ala HuggingFace) lewat [JinjaTemplate].
 */
object ChatTemplate {
    fun render(msgs: List<ChatMessage>, system: String): String = buildString {
        append("<|im_start|>system\n$system<|im_end|>\n")
        msgs.forEach { append("<|im_start|>${it.role}\n${it.content}<|im_end|>\n") }
        append("<|im_start|>assistant\n")
    }

    private const val CACHE_MAX = 16
    private val cache = object : LinkedHashMap<String, JinjaTemplate>(CACHE_MAX, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, JinjaTemplate>?) = size > CACHE_MAX
    }

    /** Parse [source] dengan cache LRU (template sama -> objek sama). Melempar [JinjaException] bila sintaks salah. */
    fun compile(source: String): JinjaTemplate = synchronized(cache) {
        cache[source] ?: JinjaTemplate.parse(source).also { cache[source] = it }
    }

    /**
     * Render [template] menjadi prompt. [system] (bila tidak kosong) menjadi pesan `system` pertama. Template yang
     * menolak role system (mis. Gemma memanggil `raise_exception`) dicoba ulang dengan system digabung ke pesan user pertama.
     * [bos]/[eos] boleh kosong: tokenizer native menambah BOS sendiri bila model membutuhkannya.
     * @throws JinjaException bila template gagal dirender.
     */
    fun renderJinja(
        template: JinjaTemplate,
        messages: List<ChatMessage>,
        system: String,
        bos: String = "",
        eos: String = "",
        tools: List<Any?>? = null,
        addGenerationPrompt: Boolean = true,
    ): String {
        fun run(msgs: List<ChatMessage>): String {
            val vars = LinkedHashMap<String, Any?>()
            vars["messages"] = msgs.map { toMap(it) }.toMutableList()
            vars["add_generation_prompt"] = addGenerationPrompt
            vars["bos_token"] = bos
            vars["eos_token"] = eos
            if (!tools.isNullOrEmpty()) vars["tools"] = tools
            return template.render(vars)
        }
        val withSystem = if (system.isNotBlank()) listOf(ChatMessage("system", system)) + messages else messages
        try {
            return run(withSystem)
        } catch (e: JinjaException) {
            if (system.isBlank()) throw e
            val i = messages.indexOfFirst { it.role == "user" }
            val merged = if (i >= 0) messages.toMutableList().also { it[i] = it[i].copy(content = system + "\n\n" + it[i].content) }
                         else listOf(ChatMessage("user", system)) + messages
            return try { run(merged) } catch (_: JinjaException) { throw e }
        }
    }

    private fun toMap(m: ChatMessage): MutableMap<String, Any?> {
        val o = LinkedHashMap<String, Any?>()
        o["role"] = m.role
        o["content"] = m.content
        if (m.toolCalls.isNotEmpty()) o["tool_calls"] = m.toolCalls.map { c ->
            mapOf("id" to c.id, "type" to "function", "function" to mapOf("name" to c.name, "arguments" to parseArgs(c.argumentsJson)))
        }.toMutableList()
        m.toolCallId?.let { o["tool_call_id"] = it }
        return o
    }

    /** Template HF mengharapkan `arguments` sebagai dict; bila bukan objek JSON valid, kirim apa adanya sebagai string. */
    private fun parseArgs(json: String): Any? = runCatching { conv(Json.parseToJsonElement(json)) }.getOrDefault(json)

    private fun conv(e: JsonElement): Any? = when (e) {
        is JsonNull -> null
        is JsonPrimitive -> if (e.isString) e.content else e.booleanOrNull ?: e.longOrNull ?: e.doubleOrNull
        is JsonArray -> e.map { conv(it) }.toMutableList()
        is JsonObject -> LinkedHashMap<String, Any?>().also { m -> e.forEach { (k, v) -> m[k] = conv(v) } }
    }
}
