package com.neuron.hf

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.atomic.AtomicLongArray

/** Satu aliran Range yang terbuka. [cancel] memutus koneksi dari thread lain (membangunkan read yang sedang menunggu). */
class OpenRange(val stream: InputStream, val cancel: () -> Unit)

/** Sumber byte per rentang inklusif [from, toInclusive]. Wajib melempar bila server tidak membalas rentang yang diminta. */
fun interface RangeSource { fun open(from: Long, toInclusive: Long): OpenRange }

/**
 * Unduh satu berkas lewat BEBERAPA koneksi sekaligus (segmen Range paralel) dan tetap bisa dilanjutkan.
 *
 * Data ditulis ke "<target>.segs" (berkas ukuran penuh, sparse) dan kemajuan tiap segmen dicatat di "<target>.segs.meta".
 * Berkas ".part" BARU muncul setelah semua segmen lengkap (rename atomik), jadi [HfFiles.fetchVerified] tidak pernah
 * melihat berkas berlubang dan skema lama (satu aliran, lanjut dari panjang .part) tetap utuh.
 *
 * Catatan keamanan kemajuan: meta hanya ditulis SETELAH data di-flush ke disk, jadi meta tidak pernah mengklaim lebih
 * banyak dari yang benar-benar tertulis. Bila meta tidak cocok (revision/ukuran/jumlah segmen berbeda), mulai dari nol.
 */
object ParallelFetch {
    /** Di bawah ukuran ini satu aliran sudah cukup; biaya membuka banyak koneksi tidak sebanding. */
    const val MIN_PARALLEL_BYTES = 16L shl 20
    const val MIN_SEGMENT_BYTES = 4L shl 20
    const val MAX_SEGMENTS = 16
    private const val BUF = 256 * 1024
    private const val MAX_FAILS = 4
    private const val SAVE_EVERY_MS = 3_000L
    private const val TICK_MS = 250L

    fun segsOf(target: File) = File(target.path + ".segs")
    fun metaOf(target: File) = File(target.path + ".segs.meta")

    fun segmentsFor(total: Long, max: Int = MAX_SEGMENTS, minSegment: Long = MIN_SEGMENT_BYTES): Int =
        (total / minSegment).toInt().coerceIn(1, max.coerceAtLeast(1))

    /** Batas [awal, akhirEksklusif) tiap segmen; menutup seluruh [0, total) tanpa celah dan tanpa tumpang tindih. */
    fun bounds(total: Long, n: Int): List<Pair<Long, Long>> {
        val size = (total + n - 1) / n
        return (0 until n).map { i -> (i * size) to minOf(total, (i + 1) * size) }.filter { it.first < it.second }
    }

    class Meta(val revision: String, val total: Long, val done: LongArray)

    fun readMeta(f: File): Meta? = try {
        val l = f.readLines()
        require(l.size >= 5 && l[0] == "v1")
        val done = if (l[4].isBlank()) LongArray(0) else l[4].split(',').map { it.trim().toLong() }.toLongArray()
        Meta(l[1], l[2].toLong(), done).takeIf { it.done.size == l[3].toInt() }
    } catch (_: Exception) { null }

    fun writeMeta(f: File, m: Meta) {
        val tmp = File(f.path + ".tmp")
        tmp.writeText("v1\n${m.revision}\n${m.total}\n${m.done.size}\n${m.done.joinToString(",")}\n")
        if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
    }

    /** Hapus sisa unduhan paralel (dipakai bila pengguna membatalkan dan membuang unduhan). */
    fun discard(target: File) { segsOf(target).delete(); metaOf(target).delete() }

    private fun writeFully(ch: FileChannel, buf: ByteBuffer, pos: Long) {
        var p = pos
        while (buf.hasRemaining()) p += ch.write(buf, p)
    }

    /**
     * Isi [target] (".part") sampai [total] byte. Lanjut dari kemajuan tersimpan bila cocok. Dilempar ulang bila ada segmen
     * yang gagal [MAX_FAILS] kali beruntun; kemajuan segmen lain tetap disimpan untuk dilanjutkan.
     */
    suspend fun run(
        target: File,
        revision: String,
        total: Long,
        source: RangeSource,
        maxSegments: Int = MAX_SEGMENTS,
        minSegment: Long = MIN_SEGMENT_BYTES,
        retryDelayMs: Long = 500L,
        onProgress: (done: Long, total: Long) -> Unit = { _, _ -> },
    ) {
        require(total > 0) { "ukuran berkas harus diketahui" }
        val data = segsOf(target)
        val meta = metaOf(target)
        data.parentFile?.mkdirs()
        val ranges = bounds(total, segmentsFor(total, maxSegments, minSegment))
        val n = ranges.size
        val done = AtomicLongArray(n)

        val saved = readMeta(meta)
        val usable = saved != null && saved.revision == revision && saved.total == total && saved.done.size == n &&
            data.isFile && data.length() == total &&
            saved.done.indices.all { saved.done[it] in 0L..(ranges[it].second - ranges[it].first) }
        if (usable) {
            for (i in 0 until n) done.set(i, saved!!.done[i])
        } else {
            meta.delete(); data.delete()
            RandomAccessFile(data, "rw").use { it.setLength(total) }
        }

        fun snapshot() = Meta(revision, total, LongArray(n) { done.get(it) })
        fun sum(): Long { var s = 0L; for (i in 0 until n) s += done.get(i); return s }

        val raf = RandomAccessFile(data, "rw")
        try {
            val ch = raf.channel
            coroutineScope {
                val ticker = launch {
                    var lastSave = System.currentTimeMillis()
                    while (isActive) {
                        delay(TICK_MS)
                        onProgress(sum(), total)
                        val now = System.currentTimeMillis()
                        if (now - lastSave >= SAVE_EVERY_MS) {
                            lastSave = now
                            val snap = snapshot()          // diambil SEBELUM flush: tidak pernah melebihi data yang ikut ter-flush
                            ch.force(false)
                            writeMeta(meta, snap)
                        }
                    }
                }
                try {
                    ranges.mapIndexed { i, r -> async(Dispatchers.IO) { segment(i, r.first, r.second, ch, done, source, retryDelayMs) } }.awaitAll()
                } finally {
                    ticker.cancel()
                }
            }
            ch.force(false)
        } catch (e: Throwable) {
            runCatching { raf.channel.force(false) }
            runCatching { writeMeta(meta, snapshot()) }
            throw e
        } finally {
            raf.close()
        }
        if (target.exists()) target.delete()
        check(data.renameTo(target)) { "Gagal menyelesaikan unduhan: ${target.name}" }
        meta.delete()
        onProgress(total, total)
    }

    private suspend fun segment(
        i: Int, start: Long, end: Long, ch: FileChannel, done: AtomicLongArray, source: RangeSource, retryDelayMs: Long,
    ) = coroutineScope {
        val len = end - start
        val buf = ByteArray(BUF)
        var fails = 0
        while (done.get(i) < len) {
            ensureActive()
            try {
                val open = source.open(start + done.get(i), end - 1)
                // Pembatalan coroutine tidak membangunkan read() yang sedang menunggu jaringan; closer ini memutus koneksinya.
                val closer = launch(Dispatchers.Default) { try { awaitCancellation() } finally { open.cancel() } }
                try {
                    open.stream.use { ins ->
                        while (true) {
                            val want = minOf(buf.size.toLong(), len - done.get(i)).toInt()
                            if (want <= 0) break
                            val r = ins.read(buf, 0, want)
                            if (r < 0) break
                            writeFully(ch, ByteBuffer.wrap(buf, 0, r), start + done.get(i))
                            done.addAndGet(i, r.toLong())
                            fails = 0
                            ensureActive()
                        }
                    }
                } finally {
                    closer.cancel()
                }
                if (done.get(i) < len) throw IOException("Aliran berhenti sebelum segmen selesai")
            } catch (e: IOException) {
                if (!isActive) throw CancellationException("dibatalkan")
                if (++fails >= MAX_FAILS) throw e
                delay(retryDelayMs * fails)
            }
        }
    }
}
