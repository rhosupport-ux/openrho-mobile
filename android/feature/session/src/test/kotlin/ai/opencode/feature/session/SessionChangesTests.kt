package ai.opencode.feature.session

import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import org.junit.Assert.assertEquals
import org.junit.Test

class SessionChangesTests {
    private fun edit(id: String, path: String, old: String, new: String, status: OpenCodeToolCall.Status = OpenCodeToolCall.Status.Completed) =
        OpenCodeTranscriptItem.Tool(
            id,
            OpenCodeToolCall(
                callID = id, name = "edit", status = status, output = emptyList(), metadata = emptyMap(),
                input = OpenCodeJSONValue.Object(mapOf("filePath" to OpenCodeJSONValue.Str(path), "oldString" to OpenCodeJSONValue.Str(old), "newString" to OpenCodeJSONValue.Str(new))),
            ),
        )

    @Test
    fun aFileIsListedOnceWithEveryChangeAndAFailedOneNotAtAll() {
        val files = changedFiles(
            listOf(
                edit("1", "/site/index.html", "a", "b"),
                edit("2", "/site/style.css", "c", "d", OpenCodeToolCall.Status.Error),
                edit("3", "/site/index.html", "b", "c"),
            ),
        )
        assertEquals(listOf("/site/index.html"), files.map { it.path })
        assertEquals(2 to 2, files.single().added to files.single().removed)
    }
}
