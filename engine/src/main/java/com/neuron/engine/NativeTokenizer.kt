package com.neuron.engine

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/**
 * Uji tokenisasi teks bebas terhadap kosakata sebuah berkas GGUF. Hanya membaca vocab (tanpa bobot), jadi aman
 * dipanggil dari tab Tokenizer walau model lain sedang dipakai chat. Butuh libneuron_llama.so.
 */
object NativeTokenizer {
    /** Jumlah token paling banyak yang dikembalikan; total sebenarnya tetap dilaporkan. */
    const val MAX_TOKENS = 4000

    /** Batas teks uji (byte UTF-8) agar UI dan JNI tidak terbebani tempelan raksasa. */
    const val MAX_TEXT_BYTES = 32 * 1024

    private external fun nativeTokenizeFile(path: String, text: ByteArray, addSpecial: Boolean, parseSpecial: Boolean, ids: IntArray): Array<ByteArray>?
    private external fun nativeReleaseVocab()

    /**
     * Satu token. [text] kosong dan [partial] true bila potongannya bukan UTF-8 utuh (token byte-fallback);
     * [hex] berisi byte-nya (mis. `\xE2\x82`) untuk tampilan.
     */
    data class Token(val id: Int, val text: String, val partial: Boolean, val hex: String)

    data class Result(val total: Int, val tokens: List<Token>, val textChars: Int, val textBytes: Int) {
        val truncated: Boolean get() = total > tokens.size
    }

    fun tokenize(path: String, text: String, addSpecial: Boolean = false, parseSpecial: Boolean = true): Result {
        check(LlamaCppEngine.available) { "[NATIVE] Library native tidak tersedia: ${LlamaCppEngine.loadError ?: "tidak diketahui"}" }
        val bytes = text.toByteArray(Charsets.UTF_8)
        require(bytes.size <= MAX_TEXT_BYTES) { "Teks uji terlalu panjang (maksimal ${MAX_TEXT_BYTES / 1024} KB)" }
        val ids = IntArray(MAX_TOKENS + 1)
        val pieces = nativeTokenizeFile(path, bytes, addSpecial, parseSpecial, ids)
            ?: error("Tokenisasi gagal tanpa pesan error. Lihat logcat NeuroN-llama.")
        return build(ids, pieces, text.length, bytes.size)
    }

    /** Bebaskan kosakata yang di-cache (dipanggil saat tab Tokenizer ditutup). Aman dipanggil tanpa native. */
    fun release() {
        if (LlamaCppEngine.available) nativeReleaseVocab()
    }

    /**
     * Susun hasil dari keluaran native. [ids] berisi id token lalu, di elemen terakhir, jumlah token sebenarnya.
     * Murni (tanpa native) agar bisa dites di JVM.
     */
    internal fun build(ids: IntArray, pieces: Array<ByteArray>, textChars: Int, textBytes: Int): Result {
        require(ids.size >= 2) { "Buffer id tidak valid" }
        val total = ids[ids.size - 1]
        val shown = minOf(pieces.size, ids.size - 1)
        val tokens = List(shown) { decode(ids[it], pieces[it]) }
        return Result(maxOf(total, tokens.size), tokens, textChars, textBytes)
    }

    internal fun decode(id: Int, bytes: ByteArray): Token {
        val decoder = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        return try {
            Token(id, decoder.decode(ByteBuffer.wrap(bytes)).toString(), false, "")
        } catch (_: CharacterCodingException) {
            Token(id, "", true, bytes.joinToString("") { "\\x%02X".format(it.toInt() and 0xFF) })
        }
    }
}
