package com.neuron.engine

import com.neuron.model.ChatParams
import com.neuron.model.ChatResponseMode

/**
 * Persona (mirip "Pals"): peran dan gaya jawaban yang dipilih pengguna di Chat. Dikirim per permintaan dari Flutter,
 * tidak disimpan di project.json. [prompt] menggantikan system prompt proyek; [temperature] (opsional) menimpa suhu.
 */
data class ChatPersona(val prompt: String, val temperature: Float? = null)

/** Instruksi gaya balasan untuk chat lokal; guardrail input/output tetap dijalankan terpisah. */
object ChatResponsePrompt {
    const val MAX_PERSONA_CHARS = 2000

    /** Terapkan persona ke parameter. Persona kosong (tanpa prompt dan suhu) tidak mengubah apa pun. Parameter asli tidak dimutasi. */
    fun withPersona(params: ChatParams, persona: ChatPersona?): ChatParams {
        if (persona == null) return params
        val prompt = persona.prompt.trim().take(MAX_PERSONA_CHARS)
        val temp = persona.temperature?.takeIf { it.isFinite() }?.coerceIn(0f, 2f)
        if (prompt.isEmpty() && temp == null) return params
        return params.copy(
            systemPrompt = if (prompt.isEmpty()) params.systemPrompt else prompt,
            temperature = temp ?: params.temperature,
        )
    }

    /** Dipasang di kedua mode: mengurangi jawaban yang dikarang model kecil. */
    const val ACCURACY =
        "Akurasi: jawab hanya yang Anda yakini benar. Jika tidak tahu atau ragu, katakan terus terang; jangan mengarang fakta, angka, kutipan, nama, atau tautan. " +
            "Balas dalam bahasa yang sama dengan pengguna. Untuk hitungan atau kode, kerjakan langkah demi langkah dan periksa ulang hasilnya sebelum menjawab. " +
            "Jika pertanyaan kurang jelas, ajukan satu pertanyaan klarifikasi singkat."

    fun apply(params: ChatParams, mode: ChatResponseMode): ChatParams {
        val instruction = when (mode) {
            ChatResponseMode.PRIVATE ->
                "Mode balasan privat: perlakukan percakapan sebagai konteks pribadi. Hindari mengulang token, kata sandi, kredensial, atau data sangat sensitif. Jika pesan memuat rahasia, jangan tampilkan kembali; minta pengguna menyamarkannya dan tetap bantu bagian aman yang tidak memerlukan rahasia tersebut."
            ChatResponseMode.OPEN ->
                "Mode balasan terbuka: jawab pertanyaan yang beragam secara langsung, ramah, dan informatif; jangan menolak permintaan yang wajar dan aman tanpa alasan relevan. Tetap ikuti guardrail aplikasi dan batas keselamatan yang berlaku. Mode ini bukan jaminan bahwa semua permintaan dapat dijawab."
        }
        val base = params.systemPrompt.trimEnd()
        val full = "$instruction\n\n$ACCURACY"
        return params.copy(systemPrompt = if (base.isEmpty()) full else "$base\n\n$full")
    }
}
