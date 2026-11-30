package com.neuron.engine

import com.neuron.model.*
import kotlinx.coroutines.flow.Flow

/** Satu panggilan alat gaya OpenAI: [argumentsJson] adalah STRING JSON (bukan objek), persis seperti di API OpenAI. */
data class ToolCall(val id: String, val name: String, val argumentsJson: String)

data class ChatMessage(
    val role: String,
    val content: String,
    val images: List<String> = emptyList(),
    /** Hanya untuk role "assistant": panggilan alat yang diminta model pada giliran itu. */
    val toolCalls: List<ToolCall> = emptyList(),
    /** Hanya untuk role "tool": id panggilan yang dijawab pesan ini. */
    val toolCallId: String? = null,
)  // images: data URL (vision belum didukung engine lokal; diabaikan)

/**
 * Statistik generate terakhir. `promptTokens` = 0 bila engine tidak melaporkannya (llama.cpp lokal saat ini hanya
 * menghitung token yang dihasilkan). `millis` = waktu dari permintaan dikirim sampai stream selesai.
 */
data class GenStats(
    val promptTokens: Int = 0,
    val completionTokens: Int = 0,
    val millis: Long = 0,
    /** Token prompt yang dipakai ulang dari prefix cache (tidak diproses ulang). */
    val reusedTokens: Int = 0,
    /** Lama memproses prompt (prefill) saja, tanpa generate. 0 = tidak diketahui. */
    val prefillMillis: Long = 0,
    /** Waktu dari permintaan sampai token pertama dihasilkan (TTFT). 0 = tidak diketahui. */
    val firstTokenMillis: Long = 0,
) {
    val tokensPerSecond: Double get() = if (millis > 0) completionTokens * 1000.0 / millis else 0.0
    /** Kecepatan prefill (token/detik) hanya untuk token yang benar-benar diproses; 0 bila tidak diketahui. */
    val prefillTokensPerSecond: Double get() {
        val processed = promptTokens - reusedTokens
        return if (prefillMillis > 0 && processed > 0) processed * 1000.0 / prefillMillis else 0.0
    }
}

/** Kontrak tunggal. UI, server lokal, RAG, dan Copilot hanya bicara lewat interface ini. */
interface InferenceEngine {
    suspend fun load(project: AiProject)
    fun chat(messages: List<ChatMessage>, params: ChatParams): Flow<String>   // stream token
    suspend fun embed(text: String): FloatArray
    suspend fun unload()

    /** Statistik generate yang terakhir selesai (null bila belum ada). Baca di dalam EngineHub.gate agar tidak tertukar. */
    val lastStats: GenStats? get() = null
}

/** Contoh satu putaran uji kecepatan (ala llama-bench). Waktu dalam milidetik. */
data class BenchSample(val ppMs: Double, val tgMs: Double, val ppTokens: Int, val tgTokens: Int) {
    val ppTps: Double get() = if (ppMs > 0) ppTokens * 1000.0 / ppMs else 0.0
    val tgTps: Double get() = if (tgMs > 0) tgTokens * 1000.0 / tgMs else 0.0
}

/** Engine yang bisa diuji kecepatannya dan diubah jumlah thread-nya tanpa memuat ulang model. */
interface BenchCapable {
    suspend fun bench(pp: Int, tg: Int): BenchSample
    suspend fun setThreads(n: Int)
    /** Hentikan uji yang sedang berjalan (aman dipanggil kapan saja). */
    fun cancelBench()
}
