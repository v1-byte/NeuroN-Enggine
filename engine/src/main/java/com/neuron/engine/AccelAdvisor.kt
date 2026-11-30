package com.neuron.engine

/** Satu perangkat komputasi yang dilaporkan ggml (CPU, GPU, atau akselerator seperti NPU). */
data class ComputeDevice(
    val backend: String,        // nama registri backend, mis. "CPU", "Vulkan", "OpenCL"
    val name: String,
    val description: String,
    val type: Int,              // GGML_BACKEND_DEVICE_TYPE_*: 0 = CPU; nilai lain tergantung versi ggml
    val freeBytes: Long,
    val totalBytes: Long,
) {
    val isCpu: Boolean get() = type == TYPE_CPU
    companion object { const val TYPE_CPU = 0 }
}

/** Satu pilihan yang diuji di benchmark akselerasi: id backend + jumlah layer yang di-offload. */
data class AccelCandidate(val id: String, val label: String, val gpuLayers: Int)

/** Logika murni (tanpa JNI) untuk memilih kandidat akselerasi dari perangkat yang terdeteksi. */
object AccelAdvisor {
    /** Cukup besar agar semua layer model masuk GPU; llama.cpp memotongnya ke jumlah layer sebenarnya. */
    const val ALL_LAYERS = 99

    /** Parse keluaran `nativeBackendInfo`: satu perangkat per baris, 6 kolom dipisah tab. Baris rusak dilewati. */
    fun parseDevices(raw: String): List<ComputeDevice> = raw.lineSequence().mapNotNull { line ->
        val f = line.split('\t')
        if (f.size < 6) null
        else ComputeDevice(f[0], f[1], f[2], f[3].trim().toIntOrNull() ?: -1, f[4].trim().toLongOrNull() ?: 0L, f[5].trim().toLongOrNull() ?: 0L)
    }.toList()

    /** Id backend yang dikenal NeuroN dari nama registri ggml, atau null (mis. BLAS, RPC, tak dikenal). */
    fun backendId(reg: String): String? {
        val r = reg.lowercase()
        return when {
            "vulkan" in r -> "vulkan"
            "opencl" in r -> "opencl"
            "hexagon" in r || "htp" in r -> "hexagon"
            else -> null
        }
    }

    fun label(id: String): String = when (id) {
        "cpu" -> "CPU"
        "vulkan" -> "GPU (Vulkan)"
        "opencl" -> "GPU (OpenCL / Adreno)"
        "hexagon" -> "NPU (Hexagon)"
        else -> id
    }

    /** CPU selalu pertama (pembanding), lalu satu kandidat per backend GPU/NPU yang terdeteksi. */
    fun candidates(devices: List<ComputeDevice>): List<AccelCandidate> {
        val out = mutableListOf(AccelCandidate("cpu", label("cpu"), 0))
        val seen = mutableSetOf<String>()
        for (d in devices) {
            if (d.isCpu) continue
            val id = backendId(d.backend) ?: backendId(d.name) ?: continue
            if (seen.add(id)) out += AccelCandidate(id, label(id), ALL_LAYERS)
        }
        return out
    }
}
