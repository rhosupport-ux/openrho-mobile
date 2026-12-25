package ai.opencode.feature.media

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.model.AgentFileReference
import java.io.File
import java.io.RandomAccessFile
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StlPreviewTests {
    @get:Rule val isolation = TestIsolationRule()

    @get:Rule val temporary = TemporaryFolder()

    @Test
    fun aPrintFileIsADocumentThatTurns() {
        assertEquals(AgentFileReference.Kind.Document, AgentFileReference.Kind.of("mug.stl"))
        assertTrue(StlFile.canShow(File("mug.STL")))
        assertFalse(StlFile.canShow(File("mug.step")))
    }

    @Test
    fun theFileIsHandedOverWholeOrNotAtAll() = runBlocking {
        val file = temporary.newFile("mug.stl").apply { writeBytes(byteArrayOf(0, 1, -1)) }
        assertEquals("window.showStl('AAH/'); true", StlFile.script(file))
        assertNull(StlFile.script(File(temporary.root, "gone.stl")))
        val large = temporary.newFile("large.stl")
        RandomAccessFile(large, "rw").use { it.setLength(StlFile.LARGEST + 1) }
        assertNull(StlFile.script(large))
    }

    @Test
    fun onlyThePagesOwnWordsCount() {
        assertEquals(StlMessage.Ready, StlMessage.of("""{"t":"ready"}"""))
        assertEquals(StlMessage.Shown, StlMessage.of("""{"t":"shown","size":[80,100,90],"triangles":12}"""))
        assertEquals(StlMessage.Failed, StlMessage.of("""{"t":"failed"}"""))
        assertNull(StlMessage.of("[1]"))
        assertNull(StlMessage.of("hello"))
    }
}
