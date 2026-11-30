package com.neuron.engine

/**
 * Pratinjau chat template Jinja untuk editor: merender percakapan contoh memakai mesin yang sama dengan chat,
 * supaya hasil edit template terlihat sebelum disimpan. Murni Kotlin (tanpa native), aman dipanggil dari UI.
 */
object TemplatePreview {
    data class Result(val ok: Boolean, val text: String, val error: String?)

    /** Percakapan contoh. [SINGLE] = satu pesan pengguna; [MULTI] = pengguna, asisten, pengguna (menguji giliran ganda). */
    const val SINGLE = "single"
    const val MULTI = "multi"

    const val SAMPLE_USER = "Halo, apa kabar?"
    const val SAMPLE_ASSISTANT = "Baik! Ada yang bisa saya bantu?"
    const val SAMPLE_USER_2 = "Jelaskan apa itu GGUF."

    /** Batas ukuran sumber template agar editor tidak membeku bila ada tempelan raksasa. */
    const val MAX_SOURCE_CHARS = 200_000

    fun messages(scenario: String): List<ChatMessage> = when (scenario) {
        MULTI -> listOf(
            ChatMessage("user", SAMPLE_USER),
            ChatMessage("assistant", SAMPLE_ASSISTANT),
            ChatMessage("user", SAMPLE_USER_2),
        )
        else -> listOf(ChatMessage("user", SAMPLE_USER))
    }

    fun render(
        source: String,
        system: String = "",
        scenario: String = SINGLE,
        addGenerationPrompt: Boolean = true,
        bos: String = "",
        eos: String = "",
    ): Result {
        if (source.isBlank()) return Result(false, "", "Template kosong: engine memakai template bawaan model atau ChatML.")
        if (source.length > MAX_SOURCE_CHARS) return Result(false, "", "Template terlalu besar untuk dipratinjau (>$MAX_SOURCE_CHARS karakter).")
        return try {
            val t = ChatTemplate.compile(source)
            Result(true, ChatTemplate.renderJinja(t, messages(scenario), system, bos, eos, null, addGenerationPrompt), null)
        } catch (e: JinjaException) {
            Result(false, "", firstLine(e.message))
        } catch (e: RuntimeException) {
            Result(false, "", firstLine(e.message))
        }
    }

    private fun firstLine(m: String?): String = m?.lineSequence()?.firstOrNull()?.takeIf { it.isNotBlank() } ?: "Template tidak dapat dirender"
}
