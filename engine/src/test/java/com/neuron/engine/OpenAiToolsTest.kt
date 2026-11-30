package com.neuron.engine

import com.neuron.model.AiProject
import com.neuron.model.ChatParams
import com.neuron.model.Gbnf
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Engine palsu: membalas skrip dan mencatat pesan + parameter yang diterima. */
private class FakeEngine(private val reply: String) : InferenceEngine {
    var seenMessages: List<ChatMessage> = emptyList()
    var seenParams: ChatParams? = null
    override suspend fun load(project: AiProject) {}
    override fun chat(messages: List<ChatMessage>, params: ChatParams): Flow<String> {
        seenMessages = messages; seenParams = params
        return flowOf(reply)
    }
    override suspend fun embed(text: String) = FloatArray(0)
    override suspend fun unload() {}
}

class OpenAiToolsTest {
    private val calc = OpenAiTool("calculate", "Hitung.", """{"type":"object","properties":{"expression":{"type":"string"}},"required":["expression"]}""")
    private val time = OpenAiTool("current_time", "Waktu.")
    private var counter = 0
    private val ids: () -> String = { "call_${++counter}" }

    private fun run(e: FakeEngine, tools: List<OpenAiTool> = listOf(calc, time), choice: ToolChoice = ToolChoice.Auto, parallel: Boolean = false, msgs: List<ChatMessage> = listOf(ChatMessage("user", "2+3?"))) =
        runBlocking { OpenAiToolCalling(e, ids).complete(msgs, ChatParams(), tools, choice, parallel) }

    // ---- parsing masukan ----
    @Test fun parseToolsReadsOpenAiShape() {
        val t = OpenAiTools.parseTools("""[{"type":"function","function":{"name":"get_weather","description":"Cuaca","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}}}]""")
        assertEquals(1, t.size); assertEquals("get_weather", t[0].name); assertEquals("Cuaca", t[0].description)
        assertTrue(t[0].parametersJson.contains("\"city\""))
    }

    @Test fun parseToolsAppliesDefaultsAndRejectsBadInput() {
        assertEquals(OpenAiTool.EMPTY_OBJECT_SCHEMA, OpenAiTools.parseTools("""[{"type":"function","function":{"name":"x"}}]""")[0].parametersJson)
        assertTrue(OpenAiTools.parseTools("").isEmpty())
        fun bad(s: String) = try { OpenAiTools.parseTools(s); "" } catch (e: IllegalArgumentException) { e.message.orEmpty() }
        assertTrue(bad("{}").contains("array"))
        assertTrue(bad("""[{"type":"retrieval"}]""").contains("function"))
        assertTrue(bad("""[{"type":"function","function":{"name":"bad name"}}]""").contains("tidak valid"))
        assertTrue(bad("""[{"function":{"name":"a"}},{"function":{"name":"a"}}]""").contains("ganda"))
        assertTrue(bad("""[{"function":{"name":"a","parameters":"x"}}]""").contains("parameters"))
    }

    @Test fun parseToolChoiceVariants() {
        val tools = listOf(calc, time)
        assertEquals(ToolChoice.Auto, OpenAiTools.parseToolChoice(null, tools))
        assertEquals(ToolChoice.Auto, OpenAiTools.parseToolChoice("auto", tools))
        assertEquals(ToolChoice.None, OpenAiTools.parseToolChoice("\"none\"", tools))
        assertEquals(ToolChoice.Required, OpenAiTools.parseToolChoice("required", tools))
        assertEquals(ToolChoice.Named("calculate"), OpenAiTools.parseToolChoice("""{"type":"function","function":{"name":"calculate"}}""", tools))
        fun bad(s: String) = try { OpenAiTools.parseToolChoice(s, tools); "" } catch (e: IllegalArgumentException) { e.message.orEmpty() }
        assertTrue(bad("""{"type":"function","function":{"name":"nope"}}""").contains("nope"))
        assertTrue(bad("sometimes").contains("tidak dikenal"))
    }

    @Test fun parseMessagesHandlesToolCallsAndToolRole() {
        val m = OpenAiTools.parseMessages("""[
            {"role":"user","content":"cuaca?"},
            {"role":"assistant","content":null,"tool_calls":[{"id":"c1","type":"function","function":{"name":"get_weather","arguments":"{\"city\":\"Jakarta\"}"}}]},
            {"role":"tool","tool_call_id":"c1","content":"31C"},
            {"role":"user","content":[{"type":"text","text":"ok "},{"type":"text","text":"lanjut"}]}
        ]""")
        assertEquals(4, m.size)
        assertEquals("", m[1].content); assertEquals("get_weather", m[1].toolCalls[0].name)
        assertEquals("""{"city":"Jakarta"}""", m[1].toolCalls[0].argumentsJson)
        assertEquals("c1", m[2].toolCallId); assertEquals("ok lanjut", m[3].content)
    }

    @Test fun historyIsTranslatedToPromptMessages() {
        val hist = listOf(
            ChatMessage("user", "cuaca?"),
            ChatMessage("assistant", "", toolCalls = listOf(ToolCall("c1", "get_weather", """{"city":"Jakarta"}"""))),
            ChatMessage("tool", "31C", toolCallId = "c1"),
        )
        val p = OpenAiTools.toPromptMessages(hist)
        assertEquals("assistant", p[1].role)
        assertEquals("""<tool_call>{"name":"get_weather","arguments":{"city":"Jakarta"}}</tool_call>""", p[1].content)
        assertEquals("user", p[2].role)
        assertTrue(p[2].content, p[2].content.startsWith("<tool_response>") && p[2].content.contains("31C"))
    }

    // ---- parsing keluaran ----
    @Test fun parseOutputPlainTextIsContent() {
        val (c, calls) = OpenAiTools.parseOutput("Halo dunia", listOf(calc), ids)
        assertEquals("Halo dunia", c); assertTrue(calls.isEmpty())
    }

    @Test fun parseOutputToleratesMissingClosingTagAndLeadingText() {
        val (c, calls) = OpenAiTools.parseOutput("""Saya hitung. <tool_call>{"name":"calculate","arguments":{"expression":"2+3"}}""", listOf(calc), ids)
        assertEquals("Saya hitung.", c)
        assertEquals(1, calls.size); assertEquals("calculate", calls[0].name); assertEquals("""{"expression":"2+3"}""", calls[0].argumentsJson)
    }

    @Test fun parseOutputAcceptsArgumentsAsJsonString() {
        val (c, calls) = OpenAiTools.parseOutput("""<tool_call>{"name":"calculate","arguments":"{\"expression\":\"1+1\"}"}</tool_call>""", listOf(calc), ids)
        assertNull(c); assertEquals("""{"expression":"1+1"}""", calls[0].argumentsJson)
    }

    @Test fun parseOutputReadsSeveralCalls() {
        val txt = """<tool_call>{"name":"calculate","arguments":{"expression":"1+1"}}</tool_call>
<tool_call>{"name":"current_time","arguments":{}}</tool_call>"""
        val (_, calls) = OpenAiTools.parseOutput(txt, listOf(calc, time), ids)
        assertEquals(listOf("calculate", "current_time"), calls.map { it.name })
    }

    @Test fun parseOutputUnknownToolOrBrokenJsonFallsBackToContent() {
        val unknown = """<tool_call>{"name":"hack","arguments":{}}</tool_call>"""
        assertEquals(unknown to emptyList<ToolCall>(), OpenAiTools.parseOutput(unknown, listOf(calc), ids))
        val broken = """<tool_call>{"name":"calculate","arguments":{"expression":"""
        assertTrue(OpenAiTools.parseOutput(broken, listOf(calc), ids).second.isEmpty())
    }

    @Test fun parseOutputHandlesBracesInsideStrings() {
        val (_, calls) = OpenAiTools.parseOutput("""<tool_call>{"name":"calculate","arguments":{"expression":"a } b \" { c"}}</tool_call>""", listOf(calc), ids)
        assertEquals(1, calls.size)
        assertEquals("a } b \" { c", Json.parseToJsonElement(calls[0].argumentsJson).jsonObject["expression"]!!.jsonPrimitive.content)
    }

    // ---- grammar ----
    @Test fun toolCallGrammarIsValidAndPinsToolNames() {
        val g = OpenAiTools.grammar(listOf(calc, time), parallel = false)
        assertNull(g, Gbnf.validate(g))
        assertTrue(g, g.contains("\"\\\"calculate\\\"\"") && g.contains("\"\\\"current_time\\\"\""))
        assertTrue(g, g.contains("\"<tool_call>\"") && g.contains("\"</tool_call>\""))
        assertNull(Gbnf.validate(OpenAiTools.grammar(listOf(calc), parallel = true)))
    }

    // ---- engine ----
    @Test fun autoModeDoesNotForceGrammarAndReturnsToolCalls() {
        val e = FakeEngine("""<tool_call>{"name":"calculate","arguments":{"expression":"2+3"}}""")
        val r = run(e)
        assertEquals("tool_calls", r.finishReason); assertEquals("call_1", r.toolCalls[0].id)
        assertEquals("", e.seenParams!!.grammar)
        assertTrue(e.seenParams!!.systemPrompt.contains("calculate"))
        assertTrue(e.seenParams!!.stopSequences.contains("</tool_call>"))
    }

    @Test fun plainAnswerInAutoModeStops() {
        val r = run(FakeEngine("Hasilnya 5"))
        assertEquals("stop", r.finishReason); assertEquals("Hasilnya 5", r.content); assertTrue(r.toolCalls.isEmpty())
    }

    @Test fun requiredAndNamedForceGrammar() {
        val e = FakeEngine("""<tool_call>{"name":"calculate","arguments":{"expression":"1"}}</tool_call>""")
        run(e, choice = ToolChoice.Required)
        assertTrue(e.seenParams!!.grammar.startsWith("root ::= call"))
        assertTrue(e.seenParams!!.systemPrompt.contains("MUST call a tool"))

        val e2 = FakeEngine("""<tool_call>{"name":"calculate","arguments":{"expression":"1"}}</tool_call>""")
        run(e2, choice = ToolChoice.Named("calculate"))
        assertTrue(!e2.seenParams!!.grammar.contains("current_time"))   // hanya tool yang diminta
    }

    @Test fun noneChoiceOrNoToolsIsPlainChat() {
        val e = FakeEngine("jawaban")
        val r = run(e, choice = ToolChoice.None)
        assertEquals("jawaban", r.content); assertEquals("", e.seenParams!!.grammar)
        assertEquals("jawaban", run(FakeEngine("jawaban"), tools = emptyList()).content)
    }

    @Test fun parallelRemovesStopSequence() {
        val e = FakeEngine("x")
        run(e, parallel = true)
        assertTrue(!e.seenParams!!.stopSequences.contains("</tool_call>"))
    }

    @Test fun namedToolMissingFails() {
        try { run(FakeEngine("x"), choice = ToolChoice.Named("zzz")); throw AssertionError("harus gagal") }
        catch (e: IllegalArgumentException) { assertTrue(e.message!!.contains("zzz")) }
    }

    @Test fun toolResultsAreFedBackAsToolResponse() {
        val e = FakeEngine("Jawabannya 5.")
        run(e, msgs = listOf(
            ChatMessage("user", "2+3?"),
            ChatMessage("assistant", "", toolCalls = listOf(ToolCall("c1", "calculate", """{"expression":"2+3"}"""))),
            ChatMessage("tool", "5", toolCallId = "c1"),
        ))
        assertTrue(e.seenMessages.last().content.contains("<tool_response>"))
    }

    // ---- JSON keluaran ----
    @Test fun completionJsonMatchesOpenAiShape() {
        val c = ChatCompletion(null, listOf(ToolCall("call_9", "calculate", """{"expression":"1+1"}""")), "tool_calls")
        val o = Json.parseToJsonElement(OpenAiTools.toJson(c, model = "m.gguf", id = "chatcmpl-1")).jsonObject
        assertEquals("chat.completion", o["object"]!!.jsonPrimitive.content)
        val choice = o["choices"]!!.jsonArray[0].jsonObject
        assertEquals("tool_calls", choice["finish_reason"]!!.jsonPrimitive.content)
        val msg = choice["message"]!!.jsonObject
        assertTrue(msg["content"] is JsonNull)
        val call = msg["tool_calls"]!!.jsonArray[0].jsonObject
        assertEquals("function", call["type"]!!.jsonPrimitive.content)
        // arguments tetap STRING JSON, bukan objek (spesifikasi OpenAI)
        assertEquals("""{"expression":"1+1"}""", call["function"]!!.jsonObject["arguments"]!!.jsonPrimitive.content)
    }

    @Test fun completionJsonWithoutToolCallsOmitsToolCallsKey() {
        val o = Json.parseToJsonElement(OpenAiTools.toJson(ChatCompletion("hai", emptyList(), "stop"))).jsonObject
        val msg = o["choices"]!!.jsonArray[0].jsonObject["message"]!!.jsonObject
        assertEquals("hai", msg["content"]!!.jsonPrimitive.content); assertTrue(!msg.containsKey("tool_calls"))
        assertTrue(o is JsonObject && o["choices"] is JsonArray)
    }
}
