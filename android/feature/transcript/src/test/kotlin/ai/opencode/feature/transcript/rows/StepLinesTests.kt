package ai.opencode.feature.transcript.rows

import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.UUID

private fun step(id: String, name: String, input: Map<String, String>, status: OpenCodeToolCall.Status = OpenCodeToolCall.Status.Completed): OpenCodeTranscriptItem =
    OpenCodeTranscriptItem.Tool(
        id,
        OpenCodeToolCall(
            callID = UUID.randomUUID().toString(),
            name = name,
            status = status,
            input = OpenCodeJSONValue.Object(input.mapValues { OpenCodeJSONValue.Str(it.value) }),
            output = emptyList(),
            metadata = emptyMap(),
        ),
    )

private fun lines(vararg items: OpenCodeTranscriptItem) = StepLine.of(items.toList()).map { (it as CalmItem.Step).line }

class StepLinesTests {
    @Test fun theSameKindInARowFoldsIntoOneLine() {
        val folded = lines(
            step("r1", "read", mapOf("path" to "a/AGENTS.md")),
            step("r2", "read", mapOf("path" to "index.html")),
            step("e1", "edit", mapOf("path" to "index.html", "oldString" to "8 to 2", "newString" to "9 to 3")),
            step("e2", "edit", mapOf("path" to "index.html", "oldString" to "a", "newString" to "b")),
        )
        assertEquals(listOf("r1", "e1"), folded.map { it.id })
        assertEquals("Read" to "2 files", folded[0].verb to folded[0].thing)
        assertEquals("Edit" to "index.html ×2", folded[1].verb to folded[1].thing)
        assertEquals(2 to 2, folded[1].changed)
        assertEquals("Edit index.html ×2, done", folded[1].spoken)
    }

    @Test fun theStepInWorkAndAFailedOneStandAlone() {
        val alone = lines(
            step("s1", "bash", mapOf("command" to "npm test"), OpenCodeToolCall.Status.Error),
            step("s2", "bash", mapOf("command" to "npm test")),
            step("s3", "bash", mapOf("command" to "npm test"), OpenCodeToolCall.Status.Running),
        )
        assertEquals(3, alone.size)
        assertEquals("Run npm test, failed", alone[0].spoken)
        assertEquals("Running npm test, in progress", alone[2].spoken)
    }
}
