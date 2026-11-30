package com.neuron.copilot

import com.neuron.engine.ChatMessage
import com.neuron.engine.EngineHub
import com.neuron.engine.HistoryLimiter
import com.neuron.engine.ModelDefaults
import com.neuron.engine.InferenceEngine
import com.neuron.model.AiProject
import com.neuron.model.ChatParams
import com.neuron.project.VirtualTree
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.*

data class CopilotSuggestion(val reason: String, val changes: List<FileChange>, val rawReply: String)

/**
 * Copilot memperbaiki konfigurasi project.
 * Alur: konteks file -> balasan JSON berisi patch per file -> validasi lewat VirtualTree.write
 * -> diff untuk ditinjau -> user terima/tolak per file. Copilot tidak pernah menulis sendiri: hasil hanya berlaku lewat [applyChange].
 */
class CopilotAgent(private val brain: InferenceEngine) {

    companion object {
        /** File yang TIDAK boleh diubah Copilot: kunci API, kasus eval (agar tidak "curang"), dan file model/training. */
        val NOT_ALLOWED = setOf(
            "engine/api.json", "eval/cases.json",
            "model/quantization.json", "model/lora.json", "model/ops.json",
            "training/train.json",
        )
        val ALLOWED_PATHS: List<String> = VirtualTree.paths.filter { it !in NOT_ALLOWED }

        /** File teks biasa: harus memakai "content" berupa teks lengkap. */
        val TEXT_PATHS = setOf("chat/system_prompt.md", "model/Modelfile", "model/chat_template.jinja")

        /** Isi file ini dikirim penuh ke model (hemat context window HP). Yang lain hanya namanya. */
        val FOCUS_PATHS = listOf("chat/params.json", "chat/system_prompt.md", "knowledge/rag.json", "hardware/engine.json")

        /** Batas atas karakter contoh output dan berkas yang dibuka pengguna; dikecilkan otomatis bila konteks model tidak cukup. */
        const val MAX_CONTEXT_CHARS = 20_000
        private const val MIN_CONTEXT_CHARS = 900
        private const val ANSWER_TOKENS = 900      // sama dengan maxTokens di [ask]
        private const val RETRY_TOKENS = 200

        private const val SYSTEM_PROMPT = """Kamu Copilot untuk men-tuning model AI. Balas HANYA satu objek JSON, tanpa teks atau markdown lain:
{"reason":"alasan singkat dalam bahasa Indonesia","changes":[{"path":"...","merge":{...}}]}
Aturan:
- Untuk file JSON: isi "merge" dengan HANYA field yang diubah (JSON merge patch; null menghapus field).
- Untuk file teks (chat/system_prompt.md, model/Modelfile, model/chat_template.jinja): isi "content" dengan teks lengkap baru.
- "path" harus persis salah satu path yang diberikan.
- Ubah sesedikit mungkin. Jangan mengubah file model kecuali diminta.
- Jika tidak perlu perubahan, balas "changes":[]"""

        /**
         * Terapkan satu usulan ke project. Gagal bila isi file sudah berubah sejak saran dibuat
         * (user mengedit file itu) atau bila validasi skema gagal.
         */
        fun applyChange(project: AiProject, change: FileChange): Result<AiProject> {
            val text = change.newText ?: return Result.failure(IllegalStateException(change.error ?: "usulan kosong"))
            if (VirtualTree.read(project, change.path) != change.oldText) {
                return Result.failure(IllegalStateException("file ${change.path} sudah berubah sejak saran dibuat; minta saran ulang"))
            }
            return VirtualTree.write(project, change.path, text).mapCatching { updated ->
                val bad = Consistency.introduced(project, updated)
                if (bad.isNotEmpty()) throw IllegalStateException(bad.first())
                updated
            }
        }

        /**
         * Batalkan patch yang sudah diterima: tulis kembali [FileChange.oldText]. [FileChange.newText] di sini adalah teks yang
         * BENAR-BENAR tersimpan setelah patch diterima (bukan usulan mentah, karena VirtualTree dapat merapikan format).
         * Gagal bila file sudah diubah lagi sejak itu, supaya undo tidak menimpa suntingan pengguna.
         */
        fun undoChange(project: AiProject, change: FileChange): Result<AiProject> {
            val applied = change.newText ?: return Result.failure(IllegalStateException("riwayat patch kosong"))
            if (change.path !in VirtualTree.paths || change.path in NOT_ALLOWED) {
                return Result.failure(IllegalStateException("file ${change.path} tidak bisa dibatalkan lewat Copilot"))
            }
            if (VirtualTree.read(project, change.path) != applied) {
                return Result.failure(IllegalStateException("file ${change.path} sudah diubah lagi setelah patch diterima; batalkan manual di editor"))
            }
            return VirtualTree.write(project, change.path, change.oldText)
        }
    }

    suspend fun suggest(project: AiProject, complaint: String, sampleOutput: String, focus: String? = null, modelFacts: String = ""): CopilotSuggestion {
        val prompt = buildUserMessage(project, complaint, sampleOutput, focus, modelFacts)
        var raw = ask(prompt, temperature = 0.2f)
        var obj = parseReply(raw)
        if (obj == null) {
            // Model lokal kecil sering membalas teks bebas atau JSON rusak: beri satu kesempatan perbaikan.
            val retry = prompt + "\n\nBalasanmu sebelumnya bukan JSON valid:\n" + raw.trim().take(300) +
                "\n\nUlangi. Balas HANYA satu objek JSON sesuai format, tanpa penjelasan dan tanpa markdown."
            raw = ask(retry, temperature = 0.1f)
            obj = parseReply(raw) ?: throw IllegalStateException(
                "Model tidak menghasilkan JSON valid setelah dua percobaan. Model lokal kecil sering gagal di sini; " +
                    "coba model lokal yang lebih besar (3B ke atas)."
            )
        }
        val reason = ((obj["reason"] as? JsonPrimitive)?.contentOrNull) ?: ""
        val items = (obj["changes"] as? JsonArray).orEmpty()
        // Satu path hanya satu usulan (yang terakhir), supaya tidak saling menimpa.
        val changes = items
            .mapNotNull { el -> (el as? JsonObject)?.let { toChange(project, it) } }
            .groupBy { it.path }
            .values
            .map { it.last() }
        return CopilotSuggestion(reason, changes, raw)
    }

    private suspend fun ask(userMessage: String, temperature: Float): String = EngineHub.gate.withLock {
        brain.chat(
            listOf(ChatMessage("user", userMessage)),
            ChatParams(systemPrompt = SYSTEM_PROMPT, temperature = temperature, maxTokens = ANSWER_TOKENS),
        ).toList().joinToString("")
    }

    /** Buang blok <think> (model penalaran) lalu ambil objek JSON; null bila tidak bisa di-parse. */
    private fun parseReply(raw: String): JsonObject? =
        runCatching { extractJsonObject(raw.replace(Regex("(?s)<think>.*?</think>"), "")) }.getOrNull()

    /**
     * Susun pesan ke model. Batas atas contoh output dan berkas yang dibuka adalah [MAX_CONTEXT_CHARS] (20.000 karakter),
     * tetapi pesan harus muat di konteks yang benar-benar dimuat (contextLength proyek). Bila terlalu besar, jatah
     * dikecilkan bertahap (x0,8) sampai muat, supaya tidak berakhir error CONTEXT. Untuk memakai jatah penuh,
     * naikkan contextLength (sekitar 8192 atau lebih) di chat/params.json.
     */
    private fun buildUserMessage(project: AiProject, complaint: String, sample: String, focus: String?, modelFacts: String = ""): String {
        val ctx = ModelDefaults.effective(project).contextLength
        val reserve = maxOf(16, minOf(ANSWER_TOKENS, ctx / 4))
        // Sisakan ruang untuk satu percobaan ulang (balasan JSON rusak + instruksi, +/- 200 token).
        val budget = ctx - 1 - reserve - HistoryLimiter.estimateTokens(SYSTEM_PROMPT) - 8 - RETRY_TOKENS
        var limit = MAX_CONTEXT_CHARS
        var msg = compose(project, complaint, sample, focus, modelFacts, limit)
        while (limit > MIN_CONTEXT_CHARS && HistoryLimiter.estimateTokens(msg) > budget) {
            limit = maxOf(MIN_CONTEXT_CHARS, (limit * 0.8).toInt())
            msg = compose(project, complaint, sample, focus, modelFacts, limit)
        }
        return msg
    }

    private fun compose(project: AiProject, complaint: String, sample: String, focus: String?, modelFacts: String, limit: Int): String = buildString {
        val shown = (FOCUS_PATHS + listOfNotNull(focus)).filter { it in ALLOWED_PATHS }.distinct()
        append("Keluhan: ").append(complaint.trim().take(400)).append('\n')
        if (sample.isNotBlank()) {
            val t = sample.trim()
            append("Contoh output bermasalah:\n").append(if (t.length > limit) t.take(limit) + "\n…[dipotong, ${t.length} karakter]" else t).append('\n')
        }
        if (focus != null && focus in ALLOWED_PATHS) append("Pengguna sedang membuka file: ").append(focus).append(" (utamakan file ini bila relevan)\n")
        if (modelFacts.isNotBlank()) append("\nFakta model lokal aktif (dibaca dari header GGUF, bukan tebakan):\n").append(modelFacts.trim().take(900)).append('\n')
        append("\nIsi file fokus saat ini:\n")
        shown.forEach { path ->
            val t = VirtualTree.read(project, path)
            append("=== ").append(path).append(" ===\n")
            // File yang sedang dibuka pengguna diberi jatah penuh; file fokus lain tetap kecil.
            val cap = if (path == focus) limit else minOf(limit, 900)
            append(if (t.length > cap) t.take(cap) + "\n…[dipotong, ${t.length} karakter]" else t).append('\n')
        }
        append("\nFile lain yang boleh diubah (isinya tidak ditampilkan): ")
        append(ALLOWED_PATHS.filter { it !in shown }.joinToString(", ")).append('\n')
    }

    private fun toChange(project: AiProject, o: JsonObject): FileChange? {
        val path = (o["path"] as? JsonPrimitive)?.contentOrNull ?: return null
        val reason = ((o["reason"] as? JsonPrimitive)?.contentOrNull) ?: ""
        val old = if (path in VirtualTree.paths) VirtualTree.read(project, path) else ""
        if (path !in ALLOWED_PATHS) return FileChange(path, old, null, "file ini tidak boleh diubah Copilot", reason)

        val built = runCatching {
            if (path in TEXT_PATHS) {
                (o["content"] as? JsonPrimitive)?.contentOrNull ?: error("file teks butuh field \"content\" berupa string")
            } else {
                val merge = (o["merge"] ?: o["content"]) as? JsonObject
                val text = (o["content"] as? JsonPrimitive)?.contentOrNull
                when {
                    merge != null -> mergeJsonText(old, merge)
                    text != null -> text
                    else -> error("file JSON butuh field \"merge\" berupa objek")
                }
            }
        }
        val newText = built.getOrNull()
        val err: String? = if (built.isFailure) {
            built.exceptionOrNull()?.message?.lineSequence()?.firstOrNull() ?: "patch tidak valid"
        } else {
            val written = VirtualTree.write(project, path, built.getOrThrow())
            written.exceptionOrNull()?.message?.lineSequence()?.firstOrNull()
                ?: written.getOrNull()?.let { Consistency.introduced(project, it).firstOrNull() }
        }
        return FileChange(path, old, newText, err, reason)
    }
}
