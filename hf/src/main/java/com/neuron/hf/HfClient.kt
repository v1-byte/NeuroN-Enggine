package com.neuron.hf

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.Dispatcher
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.URLEncoder
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

@Serializable data class HfModel(val id: String, val downloads: Int = 0, val likes: Int = 0, val pipeline_tag: String? = null, val tags: List<String> = emptyList())
@Serializable data class HfSibling(val rfilename: String, val size: Long? = null)
@Serializable data class HfModelDetail(val id: String, val sha: String = "", val siblings: List<HfSibling> = emptyList())
@Serializable data class HfLfs(val sha256: String? = null, val size: Long? = null)
@Serializable data class HfTreeEntry(val type: String = "", val path: String = "", val size: Long? = null, val lfs: HfLfs? = null)

/** Pencarian & unduh dari Hugging Face Hub. Token opsional untuk model gated/privat. */
class HfClient(
    private val token: String? = null,
    private val http: OkHttpClient = OkHttpClient.Builder().dispatcher(Dispatcher().apply {
        maxRequests = 16
        maxRequestsPerHost = 16
    }).build(),
) {
    private val json = Json { ignoreUnknownKeys = true }

    /**
     * Klien khusus unduhan berkas besar: HTTP/1.1 supaya setiap segmen paralel memakai koneksi TCP sendiri.
     * Dengan HTTP/2 semua permintaan ke satu host dimultipleks di SATU koneksi, sehingga segmen paralel tidak menambah laju.
     */
    private val dlHttp: OkHttpClient by lazy {
        http.newBuilder().protocols(listOf(Protocol.HTTP_1_1)).readTimeout(45, TimeUnit.SECONDS).build()
    }

    private fun req(url: String, rangeFrom: Long? = null, rangeTo: Long? = null) = Request.Builder().url(url).apply {
        token?.let { header("Authorization", "Bearer $it") }
        rangeFrom?.let { header("Range", "bytes=$it-${rangeTo ?: ""}") }
    }.build()

    private fun encQuery(s: String) = URLEncoder.encode(s, "UTF-8")
    private fun encPath(s: String) = s.split("/").joinToString("/") { URLEncoder.encode(it, "UTF-8").replace("+", "%20") }

    private fun httpError(code: Int): String = when (code) {
        401, 403 -> "Akses ditolak ($code): model gated/privat, isi token Hugging Face"
        404 -> "Tidak ditemukan (404)"
        else -> "HTTP $code"
    }

    /** Panggilan JSON blocking; selalu dipanggil dari Dispatchers.IO. */
    private fun <T> getJson(url: String, decode: (String) -> T): T =
        http.newCall(req(url)).execute().use { r ->
            check(r.isSuccessful) { httpError(r.code) }
            decode(checkNotNull(r.body) { "body kosong" }.string())
        }

    /** filter contoh: "gguf", "text-generation", "onnx" */
    suspend fun search(query: String, filter: String? = null, sort: String = "downloads", limit: Int = 30): List<HfModel> = withContext(Dispatchers.IO) {
        val url = buildString {
            append("https://huggingface.co/api/models?search=").append(encQuery(query))
            append("&sort=").append(encQuery(sort)).append("&direction=-1&limit=").append(limit)
            filter?.let { append("&filter=").append(encQuery(it)) }
        }
        getJson(url) { json.decodeFromString<List<HfModel>>(it) }
    }

    suspend fun detail(repoId: String): HfModelDetail = withContext(Dispatchers.IO) {
        getJson("https://huggingface.co/api/models/$repoId") { json.decodeFromString<HfModelDetail>(it) }
    }

    /** Commit HEAD repository; kosong menandakan API tidak memberikan revision. */
    suspend fun revision(repoId: String): String = detail(repoId).sha

    /**
     * Seluruh entri tree repo. HF membatasi jumlah entri per respons; halaman berikutnya ditunjuk header
     * `Link: <...>; rel="next"`. Tautan hanya diikuti bila tetap di huggingface.co (token tidak bocor ke host lain).
     */
    private fun treeAll(repoId: String, revision: String): List<HfTreeEntry> {
        val out = ArrayList<HfTreeEntry>()
        var url: String? = "https://huggingface.co/api/models/$repoId/tree/$revision?recursive=true"
        var pages = 0
        while (url != null) {
            check(++pages <= MAX_TREE_PAGES) { "Daftar file repo terlalu besar (>$MAX_TREE_PAGES halaman)" }
            url = http.newCall(req(url)).execute().use { r ->
                check(r.isSuccessful) { httpError(r.code) }
                out += json.decodeFromString<List<HfTreeEntry>>(checkNotNull(r.body) { "body kosong" }.string())
                nextPageUrl(r.header("Link"))
            }
        }
        return out
    }

    /** Checksum SHA-256 per file LFS dari tree API (semua halaman). */
    suspend fun fileChecksums(repoId: String, revision: String = "main"): Map<String, String> = withContext(Dispatchers.IO) {
        treeAll(repoId, revision)
            .mapNotNull { e -> e.lfs?.sha256?.let { e.path to it } }
            .toMap()
    }

    suspend fun fileSizes(repoId: String, revision: String = "main"): Map<String, Long> = withContext(Dispatchers.IO) {
        treeAll(repoId, revision)
            .mapNotNull { entry -> entry.size?.let { entry.path to it } }
            .toMap()
    }

    /**
     * Unduh satu file dengan resume (HTTP Range). onProgress(bytesDone, total; total = -1 jika tidak diketahui).
     * Server mengabaikan Range (balas 200): file ditulis ulang dari awal. 416 (sudah lengkap): dianggap sukses.
     */
    suspend fun download(repoId: String, file: String, dest: File, revision: String = "main", onProgress: (Long, Long) -> Unit = { _, _ -> }) {
        withContext(Dispatchers.IO) {
            val url = "https://huggingface.co/$repoId/resolve/${encPath(revision.ifBlank { "main" })}/${encPath(file)}"
            dest.parentFile?.mkdirs()
            var start = if (dest.exists()) dest.length() else 0L
            http.newCall(req(url, if (start > 0) start else null)).execute().use { r ->
                if (r.code == 416) return@use
                check(r.isSuccessful) { httpError(r.code) }
                if (start > 0 && r.code != 206) start = 0L
                val body = checkNotNull(r.body) { "body kosong" }
                val len = body.contentLength()
                val total = if (len < 0) -1L else start + len
                RandomAccessFile(dest, "rw").use { raf ->
                    raf.setLength(start)
                    raf.seek(start)
                    val buf = ByteArray(1 shl 18)
                    var done = start
                    body.byteStream().use { ins ->
                        while (true) {
                            val n = ins.read(buf)
                            if (n < 0) break
                            raf.write(buf, 0, n)
                            done += n
                            onProgress(done, total)
                        }
                    }
                }
            }
        }
    }

    /** Ukuran total berkas lewat Range 0-0 (206 + Content-Range). null = server tidak mendukung Range atau gagal. */
    private fun probeTotal(url: String): Long? = try {
        dlHttp.newCall(req(url, 0L, 0L)).execute().use { r ->
            if (r.code != 206) null else r.header("Content-Range")?.substringAfterLast('/')?.toLongOrNull()?.takeIf { it > 0 }
        }
    } catch (_: IOException) { null }

    /**
     * Unduh ke [part] secepat mungkin: berkas besar memakai beberapa koneksi paralel ([ParallelFetch], resume per segmen),
     * selain itu (berkas kecil, server tanpa Range, atau sudah ada sisa .part skema lama) memakai satu aliran lewat [download].
     * Laju akhir tetap dibatasi bandwidth jaringan dan laju CDN Hugging Face, jadi tidak ada jaminan kelipatan tertentu.
     */
    suspend fun downloadFast(repoId: String, file: String, part: File, revision: String = "main", onProgress: (Long, Long) -> Unit = { _, _ -> }) {
        val rev = revision.ifBlank { "main" }
        if (part.isFile && part.length() > 0) return download(repoId, file, part, rev, onProgress)
        val url = "https://huggingface.co/$repoId/resolve/${encPath(rev)}/${encPath(file)}"
        val total = withContext(Dispatchers.IO) { probeTotal(url) }
        if (total == null || total < ParallelFetch.MIN_PARALLEL_BYTES) return download(repoId, file, part, rev, onProgress)
        part.parentFile?.mkdirs()
        ParallelFetch.run(part, rev, total, rangeSource(url), onProgress = onProgress)
    }

    private fun rangeSource(url: String) = RangeSource { from, to ->
        val call = dlHttp.newCall(req(url, from, to))
        val r = call.execute()
        val ok = r.code == 206 && r.header("Content-Range")?.startsWith("bytes $from-") == true
        if (!ok) {
            val code = r.code
            r.close()
            // 5xx/429 sementara: IOException supaya dicoba ulang. Selain itu (401/403/404/Range diabaikan) gagal tegas.
            if (code >= 500 || code == 429) throw IOException("HTTP $code")
            throw IllegalStateException(if (code == 200) "Server mengabaikan Range" else httpError(code))
        }
        OpenRange(checkNotNull(r.body) { "body kosong" }.byteStream()) { call.cancel() }
    }

    /** SHA-256 file dalam bentuk heksa huruf kecil. */
    fun sha256(f: File): String = HfFiles.sha256(f)

    /** Cocokkan checksum; expected null/kosong = tidak ada referensi, dianggap lolos. */
    fun verify(f: File, expectedSha256: String?): Boolean = HfFiles.verify(f, expectedSha256)

    /** Ukuran (byte) dari daftar file; file tanpa ukuran dihitung 0. */
    fun totalBytes(detail: HfModelDetail, filter: (String) -> Boolean = { true }): Long =
        detail.siblings.filter { filter(it.rfilename) }.sumOf { it.size ?: 0L }

    /** Pastikan ruang kosong di [dir] cukup untuk [needed] byte, plus margin 5%. */
    fun hasSpace(dir: File, needed: Long): Boolean {
        dir.mkdirs()
        return dir.usableSpace >= needed + needed / 20
    }

    /**
     * Unduh file-file terpilih ke [baseDir]/[owner__name]/... dengan struktur folder asli.
     * Semua file (dan checksum-nya) diambil dari satu commit: [revision], atau HEAD repo saat unduhan dimulai bila kosong.
     * Data ditulis ke "<file>.part" dan baru diberi nama akhir setelah SHA-256 dari Hub cocok (lihat [HfFiles]).
     * Berhenti di file pertama yang gagal.
     */
    suspend fun downloadFiles(
        repoId: String,
        files: List<String>,
        baseDir: File,
        onFile: (name: String, index: Int, count: Int) -> Unit = { _, _, _ -> },
        onProgress: (file: String, done: Long, total: Long) -> Unit = { _, _, _ -> },
        revision: String = "",
    ): List<DownloadResult> {
        require(files.isNotEmpty()) { "Tidak ada file dipilih" }
        val detail = detail(repoId)
        val rev = revision.ifBlank { detail.sha }.ifBlank { "main" }
        val sizes = detail.siblings.associate { it.rfilename to (it.size ?: 0L) }
        val needed = files.sumOf { sizes[it] ?: 0L }
        check(needed == 0L || hasSpace(baseDir, needed)) { "Ruang penyimpanan tidak cukup (butuh ~${needed / 1_000_000} MB)" }
        // Checksum opsional: jika gagal diambil, unduhan tetap jalan tanpa verifikasi.
        val sums: Map<String, String> = try { fileChecksums(repoId, rev) } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyMap() }

        val target = targetDir(baseDir, repoId)
        val results = mutableListOf<DownloadResult>()
        files.forEachIndexed { i, name ->
            onFile(name, i + 1, files.size)
            val dest = File(target, name)
            try {
                // Berkas besar: segmen paralel ke "<part>.segs" (resume lewat meta), baru di-rename ke .part saat lengkap, jadi .part
                // tidak pernah berlubang. Sisa .part skema lama dilanjutkan satu aliran dari part.length().
                val r = HfFiles.fetchVerified(name, dest, sums[name]) { part ->
                    downloadFast(repoId, name, part, rev) { done, total -> onProgress(name, done, total) }
                }
                results += r
                if (!r.ok) return results
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                results += DownloadResult(name, HfFiles.partOf(dest).let { if (it.isFile) it.length() else 0L }, ok = false, error = e.message ?: "gagal")
                return results
            }
        }
        return results
    }

    /** Unduh snapshot: semua file yang lolos [filter]. */
    suspend fun downloadRepo(repoId: String, baseDir: File, filter: (String) -> Boolean = { true }, onFile: (String, Int, Int) -> Unit = { _, _, _ -> }, onProgress: (String, Long, Long) -> Unit = { _, _, _ -> }): List<DownloadResult> {
        val names = detail(repoId).siblings.map { it.rfilename }.filter(filter)
        return downloadFiles(repoId, names, baseDir, onFile, onProgress)
    }

    companion object {
        /** Folder hasil unduhan satu repo: base/owner__name. */
        fun targetDir(base: File, repoId: String): File = File(base, repoId.replace("/", "__"))
    }
}

private const val MAX_TREE_PAGES = 200

/** Ambil URL `rel="next"` dari header Link; null bila tidak ada atau bukan https://huggingface.co/. */
internal fun nextPageUrl(link: String?): String? =
    link?.split(",")
        ?.firstOrNull { it.contains("rel=\"next\"") }
        ?.substringAfter("<", "")
        ?.substringBefore(">", "")
        ?.trim()
        ?.takeIf { it.startsWith("https://huggingface.co/") }
