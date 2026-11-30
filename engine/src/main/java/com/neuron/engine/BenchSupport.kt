package com.neuron.engine

/** Hasil perkiraan apakah model muat di RAM perangkat. */
enum class FitVerdict { COMFORTABLE, TIGHT, WONT_FIT }

data class FitEstimate(
    val verdict: FitVerdict,
    /** Perkiraan kebutuhan RAM: bobot model + KV cache + overhead runtime. */
    val needBytes: Long,
    val modelBytes: Long,
    val kvBytes: Long,
    val availableBytes: Long,
)

/**
 * Perkiraan kasar "muat di HP ini?" sebelum model dimuat. Bukan jaminan: mmap, fragmentasi, dan aplikasi lain
 * memengaruhi hasil nyata. Batasnya sengaja konservatif supaya tidak menjanjikan terlalu banyak.
 */
object FitEstimator {
    const val OVERHEAD_BYTES = 300L * 1024 * 1024   // buffer compute + runtime
    const val COMFORT_RATIO = 0.70                  // butuh <= 70% RAM bebas = nyaman
    const val TIGHT_RATIO = 0.92                    // butuh <= 92% RAM bebas = mepet

    /** Ukuran KV cache: 2 (K dan V) x layer x konteks x dimensi KV x byte per elemen. */
    fun kvBytes(nLayer: Long, nCtx: Int, nEmbdKv: Long, kvType: String): Long {
        if (nLayer <= 0 || nCtx <= 0 || nEmbdKv <= 0) return 0L
        val bytesPerElem = when (kvType) { "q8_0" -> 1.0625; "q4_0" -> 0.5625; else -> 2.0 }
        return (2.0 * nLayer * nCtx * nEmbdKv * bytesPerElem).toLong()
    }

    fun estimate(modelBytes: Long, kvBytes: Long, availableBytes: Long): FitEstimate {
        val need = modelBytes.coerceAtLeast(0) + kvBytes.coerceAtLeast(0) + OVERHEAD_BYTES
        val verdict = when {
            availableBytes <= 0 -> FitVerdict.WONT_FIT
            need <= availableBytes * COMFORT_RATIO -> FitVerdict.COMFORTABLE
            need <= availableBytes * TIGHT_RATIO -> FitVerdict.TIGHT
            else -> FitVerdict.WONT_FIT
        }
        return FitEstimate(verdict, need, modelBytes, kvBytes, availableBytes)
    }
}

/** Kandidat jumlah thread untuk auto-tune. Core big.LITTLE: lebih banyak thread tidak selalu lebih cepat. */
object ThreadSweep {
    fun candidates(cores: Int): List<Int> {
        val c = cores.coerceIn(1, 32)
        if (c <= 2) return (1..c).toList()
        val out = sortedSetOf(2, c / 2, (c * 3 + 2) / 4, c - 1, c)   // c-1 sering menang: menyisakan 1 core untuk UI/OS
        return out.filter { it in 1..c }
    }
}
