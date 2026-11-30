package com.neuron.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AccelAdvisorTest {
    @Test
    fun parse_membaca_enam_kolom_dan_melewati_baris_rusak() {
        val raw = "CPU\tCPU\tARM Cortex\t0\t100\t200\nOpenCL\tGPUOpenCL\tQUALCOMM Adreno(TM) 750\t1\t0\t8000\nrusak\tcuma-dua"
        val d = AccelAdvisor.parseDevices(raw)
        assertEquals(2, d.size)
        assertTrue(d[0].isCpu)
        assertEquals("OpenCL", d[1].backend)
        assertEquals(8000L, d[1].totalBytes)
        assertTrue(!d[1].isCpu)
    }

    @Test
    fun parse_kosong_menghasilkan_daftar_kosong() {
        assertTrue(AccelAdvisor.parseDevices("").isEmpty())
    }

    @Test
    fun kandidat_selalu_mulai_dari_cpu_tanpa_duplikat() {
        val devs = listOf(
            ComputeDevice("CPU", "CPU", "x", 0, 1, 1),
            ComputeDevice("Vulkan", "Vulkan0", "Mali", 1, 1, 1),
            ComputeDevice("Vulkan", "Vulkan1", "Mali", 1, 1, 1),
            ComputeDevice("OpenCL", "GPUOpenCL", "Adreno", 1, 1, 1),
        )
        val c = AccelAdvisor.candidates(devs)
        assertEquals(listOf("cpu", "vulkan", "opencl"), c.map { it.id })
        assertEquals(0, c[0].gpuLayers)
        assertEquals(AccelAdvisor.ALL_LAYERS, c[1].gpuLayers)
    }

    @Test
    fun tanpa_gpu_hanya_cpu_dan_backend_tak_dikenal_diabaikan() {
        assertEquals(listOf("cpu"), AccelAdvisor.candidates(emptyList()).map { it.id })
        val c = AccelAdvisor.candidates(listOf(ComputeDevice("BLAS", "BLAS", "x", 2, 0, 0)))
        assertEquals(listOf("cpu"), c.map { it.id })
        assertNull(AccelAdvisor.backendId("BLAS"))
    }

    @Test
    fun npu_hexagon_dikenali_bila_suatu_hari_dibuild() {
        assertEquals("hexagon", AccelAdvisor.backendId("HTP0"))
        assertEquals("hexagon", AccelAdvisor.backendId("Hexagon"))
    }
}
