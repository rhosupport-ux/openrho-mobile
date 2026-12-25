package ai.opencode.server

import ai.opencode.server.live.directoryListing
import ai.opencode.server.model.OpenCodeProject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Where a chat runs, in words, and the paths of a Windows computer. */
class ChatPlaceTests {
    private val studio = OpenCodeServer(url = "http://localhost:9", username = "", password = "", name = "Studio PC")
    private val laptop = OpenCodeServer(url = "http://localhost:10", username = "", password = "", name = "Laptop")

    private fun place(directory: String?, project: OpenCodeProject? = null, computers: List<OpenCodeServer> = listOf(studio), isGone: Boolean = false) =
        ChatPlace.of(directory, project, studio, computers, isGone)

    @Test fun theComputerIsNamedOnlyWhenThereIsMoreThanOne() {
        assertEquals("Downloads", place("/Users/kit/Downloads").title)
        assertEquals("Downloads on Studio PC", place("/Users/kit/Downloads", computers = listOf(studio, laptop)).title)
    }

    @Test fun twoFoldersOfOneNameKeepTheirPaths() {
        val one = place("/Users/kit/work/site")
        val other = place("/Users/kit/old/site")
        assertEquals(one.title, other.title)
        assertNotEquals(one.directory, other.directory)
    }

    @Test fun aHomeFolderAMissingOneAndNoneSaySo() {
        for (home in listOf("/Users/kit", "/home/kit", "/root", "C:\\Users\\kit")) assertEquals(home, "Your home folder", place(home).title)
        assertEquals("/", place("/").title)
        assertEquals("C:\\", place("C:\\").title)
        assertEquals("This folder is gone. Pick another.", place("/srv/site", computers = listOf(studio, laptop), isGone = true).title)
        assertEquals("Choose a folder", place(null).title)
        assertEquals("Choose a folder", place("").title)
    }

    @Test fun aLongPathIsNamedByItsLastFolder() {
        val path = "/Users/kit/" + "very-long-folder-name/".repeat(8) + "site"
        assertEquals(191, path.length)
        assertEquals("site", place(path).title)
        assertEquals(path, place(path).directory)
    }

    @Test fun aProjectNamesOnlyItsOwnFolder() {
        val project = OpenCodeProject("p1", "Tidepool", "/srv/tidepool")
        assertEquals("Tidepool", place("/srv/tidepool", project).title)
        assertEquals("a copy elsewhere", "swift-otter", place("/srv/worktrees/swift-otter", project).title)
    }

    @Test fun aWindowsComputersFoldersKeepTheirDrive() {
        val listing = directoryListing("C:\\Users\\kit", "C:\\Users\\kit\\code", listOf("code\\site\\" to "directory", "code\\a.txt" to "file"))
        assertEquals("C:\\Users\\kit\\code", listing.directory)
        assertEquals(listOf("C:\\Users\\kit\\code\\site"), listing.folders)
        assertEquals("C:\\Users\\kit", directoryListing("C:\\Users\\kit", null, emptyList()).directory)
        assertEquals("C:\\", ServerPath.parent("C:\\Users"))
        assertNull(ServerPath.parent("C:\\"))
        assertNull(ServerPath.parent("/"))
        assertEquals("site", ServerPath.name("C:\\Users\\kit\\code\\site"))
        assertEquals("\\\\nas\\media\\films", ServerPath.resolve("films", "\\\\nas\\media"))
    }
}
