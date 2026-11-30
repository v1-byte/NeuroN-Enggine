package com.neuron.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ChatTemplateJinjaTest {
    private val llama3 = "{% set loop_messages = messages %}{% for message in loop_messages %}{% set content = '<|start_header_id|>' + message['role'] + '<|end_header_id|>\n\n'+ message['content'] | trim + '<|eot_id|>' %}{% if loop.index0 == 0 %}{% set content = bos_token + content %}{% endif %}{{ content }}{% endfor %}{% if add_generation_prompt %}{{ '<|start_header_id|>assistant<|end_header_id|>\n\n' }}{% endif %}"
    private val gemma = "{{ bos_token }}{% if messages[0]['role'] == 'system' %}{{ raise_exception('System role not supported') }}{% endif %}{% for message in messages %}{% if (message['role'] == 'user') != (loop.index0 % 2 == 0) %}{{ raise_exception('Conversation roles must alternate user/assistant/user/assistant/...') }}{% endif %}{% if (message['role'] == 'assistant') %}{% set role = 'model' %}{% else %}{% set role = message['role'] %}{% endif %}{{ '<start_of_turn>' + role + '\n' + message['content'] | trim + '<end_of_turn>\n' }}{% endfor %}{% if add_generation_prompt %}{{'<start_of_turn>model\n'}}{% endif %}"

    @Test fun llama3MemakaiSystemDanBos() {
        val out = ChatTemplate.renderJinja(ChatTemplate.compile(llama3), listOf(ChatMessage("user", " Halo ")), "Kamu asisten.", bos = "<|begin_of_text|>")
        assertEquals(
            "<|begin_of_text|><|start_header_id|>system<|end_header_id|>\n\nKamu asisten.<|eot_id|>" +
                "<|start_header_id|>user<|end_header_id|>\n\nHalo<|eot_id|>" +
                "<|start_header_id|>assistant<|end_header_id|>\n\n", out)
    }

    @Test fun gemmaMenolakSystemMakaSystemDigabungKePesanUserPertama() {
        val out = ChatTemplate.renderJinja(ChatTemplate.compile(gemma), listOf(ChatMessage("user", "Halo")), "Jawab singkat.", bos = "<bos>")
        assertEquals("<bos><start_of_turn>user\nJawab singkat.\n\nHalo<end_of_turn>\n<start_of_turn>model\n", out)
    }

    @Test fun gemmaTanpaSystemTidakDiubah() {
        val out = ChatTemplate.renderJinja(ChatTemplate.compile(gemma), listOf(ChatMessage("user", "Halo")), "", bos = "<bos>")
        assertEquals("<bos><start_of_turn>user\nHalo<end_of_turn>\n<start_of_turn>model\n", out)
    }

    @Test fun kegagalanBukanKarenaSystemTetapDilempar() {
        val t = ChatTemplate.compile("{{ raise_exception('selalu gagal') }}")
        try { ChatTemplate.renderJinja(t, listOf(ChatMessage("user", "a")), "sys"); fail() }
        catch (e: JinjaException) { assertEquals("selalu gagal", e.message) }
    }

    @Test fun addGenerationPromptBisaDimatikan() {
        val t = ChatTemplate.compile("{% for m in messages %}{{ m.role }}:{{ m.content }};{% endfor %}{% if add_generation_prompt %}A:{% endif %}")
        assertEquals("user:x;A:", ChatTemplate.renderJinja(t, listOf(ChatMessage("user", "x")), ""))
        assertEquals("user:x;", ChatTemplate.renderJinja(t, listOf(ChatMessage("user", "x")), "", addGenerationPrompt = false))
    }

    @Test fun toolsDiteruskanKeTemplate() {
        val t = ChatTemplate.compile("{% if tools %}{% for t in tools %}{{ t.function.name }}{% endfor %}{% else %}tanpa{% endif %}")
        val tools = listOf(mapOf("type" to "function", "function" to mapOf("name" to "cuaca")))
        assertEquals("cuaca", ChatTemplate.renderJinja(t, emptyList(), "", tools = tools))
        assertEquals("tanpa", ChatTemplate.renderJinja(t, emptyList(), ""))
    }

    @Test fun compileMemakaiCache() {
        assertTrue(ChatTemplate.compile("{{ 1 }}") === ChatTemplate.compile("{{ 1 }}"))
    }

    @Test fun chatMlCadanganTetap() {
        assertEquals("<|im_start|>system\nS<|im_end|>\n<|im_start|>user\nU<|im_end|>\n<|im_start|>assistant\n",
            ChatTemplate.render(listOf(ChatMessage("user", "U")), "S"))
    }
}
