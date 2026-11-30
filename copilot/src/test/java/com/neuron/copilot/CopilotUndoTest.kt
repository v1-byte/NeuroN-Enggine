package com.neuron.copilot

import com.neuron.model.AiProject
import com.neuron.model.EvalCase
import com.neuron.project.VirtualTree
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CopilotUndoTest {
    private val base = AiProject(name = "test")
    private val path = "chat/params.json"

    private fun patch(project: AiProject): FileChange {
        val old = VirtualTree.read(project, path)
        val merged = mergeJsonText(old, buildJsonObject { put("maxTokens", JsonPrimitive(128)) })
        return FileChange(path, old, merged)
    }

    @Test fun undo_restores_previous_text() {
        val change = patch(base)
        val applied = CopilotAgent.applyChange(base, change).getOrThrow()
        assertTrue(VirtualTree.read(applied, path) != change.oldText)
        val record = FileChange(path, change.oldText, VirtualTree.read(applied, path))
        val restored = CopilotAgent.undoChange(applied, record).getOrThrow()
        assertEquals(change.oldText, VirtualTree.read(restored, path))
    }

    @Test fun undo_is_refused_when_file_was_edited_after_apply() {
        val change = patch(base)
        val applied = CopilotAgent.applyChange(base, change).getOrThrow()
        val appliedText = VirtualTree.read(applied, path)
        val edited = VirtualTree.write(applied, path, mergeJsonText(appliedText, buildJsonObject { put("maxTokens", JsonPrimitive(64)) })).getOrThrow()
        val result = CopilotAgent.undoChange(edited, FileChange(path, change.oldText, appliedText))
        assertTrue(result.isFailure)
        assertTrue(result.exceptionOrNull()!!.message!!.contains("diubah lagi"))
    }

    @Test fun undo_is_refused_for_forbidden_and_unknown_paths() {
        val forbidden = FileChange("eval/cases.json", "{}", "{}")
        assertTrue(CopilotAgent.undoChange(base, forbidden).isFailure)
        val unknown = FileChange("tidak/ada.json", "a", "b")
        assertTrue(CopilotAgent.undoChange(base, unknown).isFailure)
        assertTrue(CopilotAgent.undoChange(base, FileChange(path, "x", null)).isFailure)
    }

    @Test fun eval_compare_reports_each_verdict() {
        val ok = EvalCase(name = "ok", prompt = "p", mustContain = listOf("jakarta"))
        val bad = EvalCase(name = "bad", prompt = "p", mustNotContain = listOf("maaf"))
        val before = listOf(
            EvalRunner.score("a", ok, "Bandung"),
            EvalRunner.score("b", bad, "Maaf saya tidak tahu"),
            EvalRunner.score("c", ok, "Jakarta"),
            EvalRunner.score("d", ok, "Medan"),
        )
        val after = listOf(
            EvalRunner.score("a", ok, "Jakarta"),
            EvalRunner.score("b", bad, "Maaf lagi"),
            EvalRunner.score("c", ok, "Ibu kota: JAKARTA"),
            EvalRunner.score("d", ok, "Medan"),
        )
        // b: sebelum gagal (mengandung "maaf"), sesudah tetap gagal
        val verdicts = EvalRunner.compare(before, after).associate { it.first to it.second }
        assertEquals(Verdict.IMPROVED, verdicts["a"])
        assertEquals(Verdict.STILL_FAIL, verdicts["b"])
        assertEquals(Verdict.STILL_PASS, verdicts["c"])
        assertEquals(Verdict.STILL_FAIL, verdicts["d"])
    }

    @Test fun eval_compare_detects_regression_and_empty_output_fails() {
        val c = EvalCase(name = "k", prompt = "p", mustContain = listOf("halo"))
        val before = listOf(EvalRunner.score("k", c, "halo dunia"))
        val after = listOf(EvalRunner.score("k", c, ""))
        assertEquals(Verdict.REGRESSED, EvalRunner.compare(before, after).single().second)
        assertTrue(!after.single().passed)
    }

    @Test fun eval_result_map_has_fields_used_by_flutter() {
        val m = EvalRunner.score("n", EvalCase(prompt = "p", mustContain = listOf("x")), "y").toUiMap()
        assertEquals(setOf("name", "output", "passed", "missing", "forbidden"), m.keys)
        assertEquals(false, m["passed"])
        assertEquals(listOf("x"), m["missing"])
    }
}
