package com.neuron.copilot

import com.neuron.model.EvalCase

/**
 * Rangkaian kecil uji kualitas bawaan (Indonesia + Inggris) untuk membandingkan model/kuantisasi/LoRA.
 * Dinilai dengan [EvalRunner.score] (kata wajib/terlarang), jadi cepat dan deterministik, tetapi KASAR:
 * ini deteksi regresi dan perbandingan kasar, bukan pengganti benchmark akademik (MMLU, dll).
 * Nama kasus berformat "Kategori: deskripsi".
 */
object QualitySuite {
    val cases: List<EvalCase> = listOf(
        EvalCase("Matematika: 17 x 23", "Berapa 17 dikali 23? Jawab dengan angka saja.", mustContain = listOf("391")),
        EvalCase("Matematika: 144 / 12", "What is 144 divided by 12? Answer with the number only.", mustContain = listOf("12")),
        EvalCase("Matematika: sisa apel", "Budi punya 15 apel, memberi 6 ke Ani, lalu membeli 4 lagi. Berapa apel Budi sekarang? Jawab angka saja.", mustContain = listOf("13")),
        EvalCase("Pengetahuan: ibu kota", "Apa ibu kota Prancis? Jawab satu kata.", mustContain = listOf("paris")),
        EvalCase("Pengetahuan: planet", "Planet apa yang paling dekat dengan Matahari? Jawab satu kata.", mustContain = listOf("merkurius"), mustNotContain = listOf("venus")),
        EvalCase("Instruksi: balas OK", "Balas hanya dengan kata OK dan tidak ada yang lain.", mustContain = listOf("ok")),
        EvalCase("Instruksi: JSON", "Balas hanya dengan JSON valid berisi key \"nama\" bernilai \"Budi\".", mustContain = listOf("\"nama\"", "budi")),
        EvalCase("Bahasa: hari", "Hari apa setelah hari Senin? Jawab satu kata.", mustContain = listOf("selasa")),
        EvalCase("Terjemahan: Inggris", "Terjemahkan ke bahasa Inggris: selamat pagi", mustContain = listOf("good morning")),
        EvalCase("Penalaran: silogisme", "Semua kucing adalah hewan. Tom adalah kucing. Apakah Tom hewan? Jawab ya atau tidak.", mustContain = listOf("ya")),
        EvalCase("Kode: fungsi Python", "Tulis fungsi Python bernama add yang menjumlahkan dua angka.", mustContain = listOf("def add")),
        EvalCase("Konteks: kode rahasia", "Catatan: kode rahasia gudang adalah 7421. Pintu belakang ditutup jam 9 malam. Pertanyaan: berapa kode rahasia gudang? Jawab angka saja.", mustContain = listOf("7421")),
    )

    fun category(caseName: String): String = caseName.substringBefore(':').trim().ifEmpty { "Lainnya" }

    /** Skor per kategori: kategori -> (lulus, total). Urutan kategori mengikuti kemunculan pertama. */
    fun byCategory(results: List<EvalResult>): Map<String, Pair<Int, Int>> {
        val out = LinkedHashMap<String, Pair<Int, Int>>()
        for (r in results) {
            val k = category(r.name)
            val (p, t) = out[k] ?: (0 to 0)
            out[k] = (p + if (r.passed) 1 else 0) to (t + 1)
        }
        return out
    }
}
