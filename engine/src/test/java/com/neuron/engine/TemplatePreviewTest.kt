package com.neuron.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TemplatePreviewTest {
    private val chatml = "{% for m in messages %}<|im_start|>{{ m['role'] }}\n{{ m['content'] }}<|im_end|>\n{% endfor %}" +
        "{% if add_generation_prompt %}<|im_start|>assistant\n{% endif %}"

    @Test
    fun satu_giliran_dengan_system_dan_prompt_generasi() {
        val r = TemplatePreview.render(chatml, system = "Kamu ramah.")
        assertTrue(r.error, r.ok)
        assertEquals(
            "<|im_start|>system\nKamu ramah.<|im_end|>\n<|im_start|>user\nHalo, apa kabar?<|im_end|>\n<|im_start|>assistant\n",
            r.text,
        )
    }

    @Test
    fun prompt_generasi_bisa_dimatikan() {
        val r = TemplatePreview.render(chatml, addGenerationPrompt = false)
        assertTrue(r.ok)
        assertFalse(r.text.endsWith("<|im_start|>assistant\n"))
    }

    @Test
    fun skenario_multi_memuat_tiga_giliran() {
        val r = TemplatePreview.render(chatml, scenario = TemplatePreview.MULTI)
        assertTrue(r.ok)
        assertTrue(r.text.contains(TemplatePreview.SAMPLE_ASSISTANT))
        assertTrue(r.text.contains(TemplatePreview.SAMPLE_USER_2))
    }

    @Test
    fun bos_dan_eos_tersedia_sebagai_variabel() {
        val r = TemplatePreview.render("{{ bos_token }}{{ messages[0]['content'] }}{{ eos_token }}", bos = "<s>", eos = "</s>")
        assertTrue(r.ok)
        assertEquals("<s>Halo, apa kabar?</s>", r.text)
    }

    @Test
    fun sintaks_salah_dilaporkan_sebagai_galat_bukan_crash() {
        val r = TemplatePreview.render("{% for m in messages %}{{ m['content'] }}")
        assertFalse(r.ok)
        assertNotNull(r.error)
    }

    @Test
    fun template_kosong_diberi_penjelasan() {
        val r = TemplatePreview.render("   ")
        assertFalse(r.ok)
        assertTrue(r.error!!.contains("kosong"))
    }
}
