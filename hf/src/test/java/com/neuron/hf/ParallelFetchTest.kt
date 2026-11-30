package com.neuron.hf

import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.util.Collections

/** Unduhan paralel harus menghasilkan byte yang sama persis, dan bisa dilanjutkan tanpa mengunduh ulang segmen yang selesai. */
class ParallelFetchTest {
    private val dir: File = Files.createTempDirectory("hf-par").toFile()
    private val total = 1_000_000
    private val content = ByteArray(total) { (it * 31 + 7).toByte() }
    private val target = File(dir, "owner__repo/model.gguf.part")

    @After fun cleanup() { dir.deleteRecursively() }

    private class FlakyStream(private val inner: InputStream, private val failAfter: Int) : InputStream() {
        private var n = 0
        override fun read(): Int = throw UnsupportedOperationException()
        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (failAfter in 0..n) throw IOException("jaringan putus")
            val cap = if (failAfter < 0) len else minOf(len, failAfter - n)
            val r = inner.read(b, off, cap)
            if (r > 0) n += r
            return r
        }
    }

    /** Server palsu. [requests] mencatat (from, to) tiap permintaan; [failFirstOpens] = berapa open pertama yang putus di tengah. */
    private fun source(requests: MutableList<LongRange>, failFirstOpens: Int = 0): RangeSource {
        var opens = 0
        return RangeSource { from, to ->
            requests += from..to
            val slice = ByteArrayInputStream(content, from.toInt(), (to - from + 1).toInt())
            val fail = synchronized(requests) { opens++ < failFirstOpens }
            OpenRange(if (fail) FlakyStream(slice, 1000) else slice) {}
        }
    }

    private fun run(requests: MutableList<LongRange>, rev: String = "r1", flaky: Int = 0) = runBlocking {
        ParallelFetch.run(target, rev, total.toLong(), source(requests, flaky), maxSegments = 4, minSegment = 100_000, retryDelayMs = 0)
    }

    @Test fun boundsCoverEverythingWithoutGaps() {
        val b = ParallelFetch.bounds(1003, 4)
        assertEquals(0L, b.first().first); assertEquals(1003L, b.last().second)
        for (i in 1 until b.size) assertEquals(b[i - 1].second, b[i].first)
    }

    @Test fun segmentCountIsClamped() {
        assertEquals(1, ParallelFetch.segmentsFor(1_000, 16, 4L shl 20))
        assertEquals(16, ParallelFetch.segmentsFor(10L shl 30, 16, 4L shl 20))
    }

    @Test fun downloadsIdenticalBytesAndLeavesOnlyPart() {
        val req = Collections.synchronizedList(mutableListOf<LongRange>())
        run(req)
        assertArrayEquals(content, target.readBytes())
        assertEquals(4, req.size)
        assertFalse(ParallelFetch.segsOf(target).exists()); assertFalse(ParallelFetch.metaOf(target).exists())
    }

    @Test fun midStreamDropResumesFromTheLastByteAndStillMatches() {
        val req = Collections.synchronizedList(mutableListOf<LongRange>())
        run(req, flaky = 2)
        assertArrayEquals(content, target.readBytes())
        assertTrue("harus ada permintaan lanjutan", req.size > 4)
    }

    @Test fun savedProgressIsResumedWithoutRedownloadingFinishedSegments() {
        // Segmen pertama (0 .. 250000) sudah lengkap di disk dan tercatat di meta.
        val segs = ParallelFetch.segsOf(target).also { it.parentFile.mkdirs() }
        val seed = ByteArray(total).also { content.copyInto(it, 0, 0, 250_000) }
        segs.writeBytes(seed)
        ParallelFetch.writeMeta(ParallelFetch.metaOf(target), ParallelFetch.Meta("r1", total.toLong(), longArrayOf(250_000, 0, 0, 0)))
        val req = Collections.synchronizedList(mutableListOf<LongRange>())
        run(req)
        assertArrayEquals(content, target.readBytes())
        assertTrue("segmen 1 tidak boleh diminta lagi", req.none { it.first < 250_000 })
        assertEquals(3, req.size)
    }

    @Test fun metaFromAnotherRevisionIsDiscardedAndStartsOver() {
        val segs = ParallelFetch.segsOf(target).also { it.parentFile.mkdirs() }
        segs.writeBytes(ByteArray(total) { 9 })    // isi lama dari revision lain
        ParallelFetch.writeMeta(ParallelFetch.metaOf(target), ParallelFetch.Meta("lama", total.toLong(), longArrayOf(250_000, 250_000, 250_000, 250_000)))
        val req = Collections.synchronizedList(mutableListOf<LongRange>())
        run(req, rev = "baru")
        assertArrayEquals(content, target.readBytes())
        assertEquals(4, req.size)
    }

    @Test fun permanentFailureKeepsProgressForNextRun() {
        val failing = RangeSource { from, to ->
            if (from >= 500_000) throw IOException("HTTP 503")
            OpenRange(ByteArrayInputStream(content, from.toInt(), (to - from + 1).toInt())) {}
        }
        try {
            runBlocking { ParallelFetch.run(target, "r1", total.toLong(), failing, maxSegments = 4, minSegment = 100_000, retryDelayMs = 0) }
            fail("seharusnya gagal")
        } catch (_: IOException) {}
        assertFalse("tidak boleh ada .part berlubang", target.exists())
        assertTrue(ParallelFetch.segsOf(target).exists())
        val req = Collections.synchronizedList(mutableListOf<LongRange>())
        run(req)
        assertArrayEquals(content, target.readBytes())
    }
}
