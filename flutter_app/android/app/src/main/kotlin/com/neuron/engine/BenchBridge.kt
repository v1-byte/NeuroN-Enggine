package com.neuron.engine

import android.app.ActivityManager
import android.content.Context
import com.neuron.copilot.EvalRunner
import com.neuron.copilot.QualitySuite
import com.neuron.model.AiProject
import com.neuron.model.EvalConfig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

/**
 * MethodChannel "neuron/bench" (halaman Benchmark di Flutter). Setiap panggilan = satu langkah pendek supaya UI
 * bisa menampilkan progres dan membatalkan di antara langkah:
 *  - info                      -> perangkat, model aktif, perkiraan muat di RAM, kandidat thread
 *  - run {pp, tg}              -> satu putaran uji kecepatan: {ppMs, tgMs, ppTokens, tgTokens}
 *  - setThreads {threads}      -> ganti thread engine yang sedang dimuat (tanpa memuat ulang)
 *  - applyThreads {threads}    -> simpan ke hardware.threads proyek (model dimuat ulang pada chat berikutnya)
 *  - qualityList               -> daftar nama kasus uji kualitas
 *  - qualityRun {index}        -> hasil satu kasus: {name, passed, output, missing, ms, tokens}
 *  - accelInfo                 -> perangkat komputasi (CPU/GPU/NPU) yang dikenali build native + kandidat uji
 *  - accelRun {backend, gpuLayers} -> muat ulang model dengan pilihan itu, lalu satu uji pp128/tg32
 *  - accelRestore              -> lepas model uji; chat/benchmark berikutnya memuat dengan pengaturan proyek asli
 *  - applyAccel {backend, gpuLayers} -> simpan ke hardware.gpuBackend / numGpuLayers proyek
 *  - abPrepare {path}          -> A/B: lepas model lama, muat model [path] dari kondisi dingin: {model, modelBytes, loadMs, rssBytes, peakResetOk, gpuLayersApplied, warnings, nCtx}
 *  - abRun {path, pp, tg}      -> A/B: satu putaran uji kecepatan pada model [path] (sama seperti run)
 *  - abQuality {path, index}   -> A/B: satu kasus uji kualitas pada model [path] (sama seperti qualityRun)
 *  - cancel                    -> hentikan uji yang sedang berjalan
 * Memuat model (bila belum) terjadi pada panggilan pertama yang memerlukannya, lewat EngineHub (preflight RAM ikut berlaku).
 */
internal object BenchBridge {
    @Volatile private var active: BenchCapable? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        MethodChannel(messenger, "neuron/bench").setMethodCallHandler { call, result ->
            val a = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
            when (call.method) {
                "info" -> reply(scope, result) { info(app) }
                "run" -> reply(scope, result) { run(app, int(a, "pp", 512), int(a, "tg", 128)) }
                "setThreads" -> reply(scope, result) { setThreads(app, int(a, "threads", 4)); mapOf("ok" to true) }
                "applyThreads" -> reply(scope, result) { applyThreads(app, int(a, "threads", 4)); mapOf("ok" to true) }
                "qualityList" -> reply(scope, result) { QualitySuite.cases.map { it.name } }
                "qualityRun" -> reply(scope, result) { quality(app, int(a, "index", 0)) }
                "accelInfo" -> reply(scope, result) { accelInfo(app) }
                "accelRun" -> reply(scope, result) { accelRun(app, str(a, "backend", "cpu"), int(a, "gpuLayers", 0)) }
                "accelRestore" -> reply(scope, result) { EngineHub.unload(); mapOf("ok" to true) }
                "applyAccel" -> reply(scope, result) { applyAccel(app, str(a, "backend", "auto"), int(a, "gpuLayers", 0)); mapOf("ok" to true) }
                "abPrepare" -> reply(scope, result) { abPrepare(app, str(a, "path", "")) }
                "abRun" -> reply(scope, result) { run(app, int(a, "pp", 512), int(a, "tg", 128), str(a, "path", "")) }
                "abQuality" -> reply(scope, result) { quality(app, int(a, "index", 0), str(a, "path", "")) }
                "cancel" -> { active?.cancelBench(); result.success(true) }
                else -> result.notImplemented()
            }
        }
    }

    private fun int(a: Map<*, *>, key: String, def: Int): Int = (a[key] as? Number)?.toInt() ?: def
    private fun str(a: Map<*, *>, key: String, def: String): String = (a[key] as? String) ?: def

    private fun reply(scope: CoroutineScope, result: MethodChannel.Result, block: suspend () -> Any?) {
        scope.launch {
            runCatching { withContext(Dispatchers.IO) { block() } }
                .onSuccess { result.success(it) }
                .onFailure {
                    val failure = EngineErrors.classify(it)
                    val code = if (failure.kind == EngineErrorKind.UNKNOWN) "BENCH_ERROR" else failure.kind.code
                    result.error(code, failure.message ?: it.javaClass.simpleName, null)
                }
        }
    }

    private fun project(ctx: Context): AiProject {
        val p = ProjectStore.load(ctx)
        if (p.files.modelPath.isBlank()) throw EngineException(EngineErrorKind.MODEL, "Belum ada model lokal aktif. Pilih model dulu di Model Saya.")
        return p
    }

    private suspend fun benchEngine(ctx: Context, path: String? = null): Pair<BenchCapable, AiProject> {
        val p = if (path == null) project(ctx) else abTrial(ctx, path)
        val raw = EngineHub.ensure(p)
        val e = raw as? BenchCapable ?: throw EngineException(EngineErrorKind.NATIVE, "Engine ini tidak mendukung benchmark.")
        active = e
        return e to p
    }

    private fun info(ctx: Context): Map<String, Any> {
        val p = ProjectStore.load(ctx)
        val am = ctx.getSystemService(ActivityManager::class.java)
        val mi = ActivityManager.MemoryInfo().also { am?.getMemoryInfo(it) }
        val cores = Runtime.getRuntime().availableProcessors()
        val file = File(p.files.modelPath)
        val modelBytes = if (file.isFile) file.length() else 0L
        val nCtx = ModelDefaults.effective(p).contextLength
        val kv = kvEstimate(file, nCtx, p.hardware.kvCacheType)
        val fit = FitEstimator.estimate(modelBytes, kv, mi.availMem)
        val backend = if (LlamaCppEngine.available) runCatching { LlamaCppEngine().backendInfo() }.getOrDefault("") else ""
        return mapOf(
            "model" to file.name,
            "modelBytes" to modelBytes,
            "nativeAvailable" to LlamaCppEngine.available,
            "loaded" to EngineHub.isLoaded,
            "cores" to cores,
            "totalRam" to mi.totalMem,
            "availRam" to mi.availMem,
            "backend" to backend,
            "threads" to p.hardware.threads,
            "gpuLayers" to p.hardware.numGpuLayers,
            "gpuBackend" to p.hardware.gpuBackend,
            "batch" to p.hardware.batchSizeInference,
            "flashAttn" to p.hardware.flashAttention,
            "kvType" to p.hardware.kvCacheType,
            "nCtx" to nCtx,
            "fit" to mapOf("verdict" to fit.verdict.name, "needBytes" to fit.needBytes, "kvBytes" to fit.kvBytes, "availBytes" to fit.availableBytes),
            "threadCandidates" to ThreadSweep.candidates(cores),
            "device" to "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}".trim(),
            "sdk" to android.os.Build.VERSION.SDK_INT,
        )
    }

    /** KV cache dari header GGUF; 0 bila header tidak bisa dibaca (perkiraan memakai bobot + overhead saja). */
    private fun kvEstimate(file: File, nCtx: Int, kvType: String): Long = runCatching {
        if (!file.isFile) return@runCatching 0L
        val g = GgufReader.read(file)
        val arch = g.string("general.architecture") ?: return@runCatching 0L
        fun num(k: String): Long = (g.entry("$arch.$k")?.value as? Number)?.toLong() ?: 0L
        val layers = num("block_count"); val embd = num("embedding_length")
        val heads = num("attention.head_count"); val kvHeads = num("attention.head_count_kv").takeIf { it > 0 } ?: heads
        if (layers <= 0 || embd <= 0 || heads <= 0) 0L else FitEstimator.kvBytes(layers, nCtx, embd / heads * kvHeads, kvType)
    }.getOrDefault(0L)

    private suspend fun run(ctx: Context, pp: Int, tg: Int, path: String? = null): Map<String, Any> {
        require(pp in 1..8192 && tg in 0..2048) { "pp harus 1..8192 dan tg 0..2048" }
        val (e, _) = benchEngine(ctx, path)
        val s = EngineHub.gate.withLock { e.bench(pp, tg) }
        val (rss, peak) = procMemory()
        return mapOf("ppMs" to s.ppMs, "tgMs" to s.tgMs, "ppTokens" to s.ppTokens, "tgTokens" to s.tgTokens, "rssBytes" to rss, "peakRssBytes" to peak)
    }

    /** RSS proses saat ini dan puncaknya (VmRSS, VmHWM) dalam byte dari /proc/self/status; (0, 0) bila tidak terbaca. */
    private fun procMemory(): Pair<Long, Long> = runCatching {
        var rss = 0L
        var hwm = 0L
        File("/proc/self/status").forEachLine { l ->
            val bytes = l.substringAfter(':').trim().substringBefore(' ').toLongOrNull()?.let { it * 1024 } ?: 0L
            when {
                l.startsWith("VmRSS:") -> rss = bytes
                l.startsWith("VmHWM:") -> hwm = bytes
            }
        }
        rss to hwm
    }.getOrDefault(0L to 0L)

    private suspend fun setThreads(ctx: Context, n: Int) {
        val (e, _) = benchEngine(ctx)
        EngineHub.gate.withLock { e.setThreads(n) }
    }

    private fun applyThreads(ctx: Context, n: Int) {
        require(n in 1..64) { "threads harus 1..64" }
        val p = ProjectStore.load(ctx)
        ProjectStore.save(ctx, p.copy(hardware = p.hardware.copy(threads = n)))
    }

    private fun accelInfo(ctx: Context): Map<String, Any> {
        val p = ProjectStore.load(ctx)
        val devices = if (LlamaCppEngine.available) runCatching { LlamaCppEngine().devices() }.getOrDefault(emptyList()) else emptyList()
        val soc = if (android.os.Build.VERSION.SDK_INT >= 31) "${android.os.Build.SOC_MANUFACTURER} ${android.os.Build.SOC_MODEL}".trim() else android.os.Build.HARDWARE
        return mapOf(
            "nativeAvailable" to LlamaCppEngine.available,
            "soc" to soc,
            "devices" to devices.map { mapOf("backend" to it.backend, "name" to it.name, "description" to it.description, "isCpu" to it.isCpu, "totalBytes" to it.totalBytes) },
            "candidates" to AccelAdvisor.candidates(devices).map { mapOf("id" to it.id, "label" to it.label, "gpuLayers" to it.gpuLayers) },
            "gpuBackend" to p.hardware.gpuBackend,
            "gpuLayers" to p.hardware.numGpuLayers,
        )
    }

    /**
     * Muat ulang model dengan [backend]/[gpuLayers] (hanya untuk uji; proyek tidak diubah) lalu ukur pp128/tg32.
     * `gpuLayersApplied` = 0 pada kandidat GPU berarti driver gagal dan engine jatuh ke CPU: hasilnya BUKAN kecepatan GPU.
     */
    private suspend fun accelRun(ctx: Context, backend: String, gpuLayers: Int): Map<String, Any> {
        require(backend in listOf("cpu", "vulkan", "opencl", "hexagon")) { "backend harus cpu | vulkan | opencl | hexagon" }
        require(gpuLayers in 0..999) { "gpuLayers harus 0..999" }
        val p = project(ctx)
        val trial = p.copy(hardware = p.hardware.copy(gpuBackend = backend, numGpuLayers = if (backend == "cpu") 0 else gpuLayers))
        val raw = EngineHub.ensure(trial)   // kunci cache memuat hardware, jadi model dimuat ulang dengan pilihan ini
        val e = raw as? BenchCapable ?: throw EngineException(EngineErrorKind.NATIVE, "Engine ini tidak mendukung benchmark.")
        active = e
        val s = EngineHub.gate.withLock { e.bench(128, 32) }
        val llama = raw as? LlamaCppEngine
        return mapOf(
            "ppMs" to s.ppMs, "tgMs" to s.tgMs, "ppTokens" to s.ppTokens, "tgTokens" to s.tgTokens,
            "gpuLayersApplied" to (llama?.gpuLayersApplied ?: 0),
            "warnings" to (llama?.loadWarnings ?: emptyList<String>()),
        )
    }

    private fun applyAccel(ctx: Context, backend: String, gpuLayers: Int) {
        require(backend in listOf("auto", "cpu", "vulkan", "opencl", "hexagon")) { "backend tidak dikenal: $backend" }
        require(gpuLayers in 0..999) { "gpuLayers harus 0..999" }
        val p = ProjectStore.load(ctx)
        val layers = if (backend == "cpu") 0 else gpuLayers
        ProjectStore.save(ctx, p.copy(hardware = p.hardware.copy(gpuBackend = backend, numGpuLayers = layers)))
    }

    /**
     * Proyek uji untuk A/B: model [path] dengan pengaturan hardware proyek, tetapi TANPA LoRA, template chat khusus,
     * dan Modelfile proyek (semuanya terikat ke model aktif), supaya dua model diperlakukan sama (template bawaan GGUF).
     * Proyek yang tersimpan tidak diubah.
     */
    private fun abTrial(ctx: Context, path: String): AiProject {
        require(path.isNotBlank()) { "Path model kosong." }
        val f = File(path)
        require(f.isFile && f.name.endsWith(".gguf", ignoreCase = true)) { "Bukan berkas GGUF yang ada: ${f.name}" }
        val p = project(ctx)
        return p.copy(files = p.files.copy(modelPath = path, loraPath = "", chatTemplate = "", modelfile = ""))
    }

    /** Reset puncak RSS (VmHWM) lewat /proc/self/clear_refs bila diizinkan; true bila puncak sekarang kira-kira sama dengan RSS sekarang. */
    private fun resetPeakRss(): Boolean = runCatching {
        File("/proc/self/clear_refs").writeText("5")
        val (rss, hwm) = procMemory()
        rss > 0 && hwm in 1L..(rss + 16L * 1024 * 1024)
    }.getOrDefault(false)

    /**
     * Muat model A/B dari kondisi dingin: lepas model lama (supaya waktu muat dan RAM tidak terbawa cache), reset puncak RAM,
     * lalu muat. `peakResetOk=false` berarti puncak RAM berikutnya (VmHWM) bisa terbawa model sebelumnya; pakai `rssBytes`.
     */
    private suspend fun abPrepare(ctx: Context, path: String): Map<String, Any> {
        val trial = abTrial(ctx, path)
        EngineHub.unload()
        val peakResetOk = resetPeakRss()
        val t0 = System.nanoTime()
        val raw = EngineHub.ensure(trial)
        val loadMs = (System.nanoTime() - t0) / 1_000_000
        val e = raw as? BenchCapable ?: throw EngineException(EngineErrorKind.NATIVE, "Engine ini tidak mendukung benchmark.")
        active = e
        val (rss, _) = procMemory()
        val llama = raw as? LlamaCppEngine
        return mapOf(
            "model" to File(path).name,
            "modelBytes" to File(path).length(),
            "loadMs" to loadMs,
            "rssBytes" to rss,
            "peakResetOk" to peakResetOk,
            "gpuLayersApplied" to (llama?.gpuLayersApplied ?: 0),
            "warnings" to (llama?.loadWarnings ?: emptyList<String>()),
            "nCtx" to ModelDefaults.effective(trial).contextLength,
        )
    }

    private suspend fun quality(ctx: Context, index: Int, path: String? = null): Map<String, Any> {
        val case = QualitySuite.cases.getOrNull(index) ?: throw IllegalArgumentException("Indeks kasus tidak valid: $index")
        val p = if (path == null) project(ctx) else abTrial(ctx, path)
        val raw = EngineHub.ensure(p)
        val one = p.copy(eval = EvalConfig(cases = listOf(case), maxTokens = 192))
        val t0 = System.nanoTime()
        val r = EvalRunner(raw).run(one).first()      // EvalRunner memegang EngineHub.gate sendiri
        val ms = (System.nanoTime() - t0) / 1_000_000
        return mapOf(
            "name" to r.name, "passed" to r.passed, "output" to r.output.trim().take(300),
            "missing" to r.missing, "ms" to ms, "tokens" to (raw.lastStats?.completionTokens ?: 0),
        )
    }
}
