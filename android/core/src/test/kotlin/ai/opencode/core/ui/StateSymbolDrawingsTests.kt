package ai.opencode.core.ui

import kotlinx.serialization.json.JsonArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class StateSymbolDrawingsTests {
    private val all = StateSymbolDrawings.parse(File("../../shared/state-symbols/state-symbols.json").readText())
    private val names = listOf("done", "pr-open", "merged", "needs-you", "sleeps", "works", "broke-off")

    @Test fun everyStateHasItsDrawingAndKnownMovements() {
        for (name in names) for (size in listOf(16f, 24f, 64f)) {
            val drawing = all.drawing(name, size)
            assertNotNull(name, drawing)
            for (move in drawing!!.hover + drawing.always) {
                assertTrue("$name ${move.kind}", move.kind == "redraw" || all.kinds[move.kind] is JsonArray)
                assertTrue(name, move.strokes.all { it in drawing.strokes.indices })
            }
        }
        assertTrue(all.drawing("works", 24f)!!.always.isNotEmpty())
        assertEquals(listOf("small", "middle", "big"), listOf(16f, 20f, 40f).map(all::cut))
        assertEquals(setOf("needs-you", "broke-off"), all.colour.keys)
    }

    @Test fun aNewStateIsDrawnStrokeByStrokeAndThenStands() {
        val done = all.drawing("done", 24f)!!
        assertEquals(0f, all.pose(done, 0, 0f, arrives = true).drawn)
        val half = all.pose(done, 0, done.strokes[0].ms / 2, arrives = true).drawn
        assertTrue(half > 0.3f && half < 1f)
        val end = all.pose(done, 0, all.arrivalEnd(done) + 1, arrives = true)
        assertEquals(StateSymbolDrawings.Pose(), end)
        assertEquals("One that already stood is whole at once", 1f, all.pose(done, 0, 0f, arrives = false).drawn)
    }

    @Test fun workingNeverRests() {
        val works = all.drawing("works", 24f)!!
        val move = works.always.first()
        val index = move.strokes.first()
        val seen = (0 until 20).map { all.pose(works, index, 100_000f + move.ms * it / 20, arrives = true) }.toSet()
        assertTrue("$seen", seen.size > 5)
    }
}
