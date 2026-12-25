package ai.opencode.server.chat

import ai.opencode.core.testing.TestIsolationRule
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test

class ChatSideModelTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test
    fun onlyTheChatAgentIsTheChatSide() {
        assertEquals(ChatSide.Chat, sideOf("chat"))
        assertEquals(ChatSide.Code, sideOf("build"))
        assertEquals(ChatSide.Code, sideOf("plan"))
        assertEquals(ChatSide.Code, sideOf(null))
    }

    @Test
    fun theFirstLookIsCodeOnlyWhenACodeChatExists() {
        assertEquals(ChatSide.Code, firstSide(hasCodeChat = true))
        assertEquals(ChatSide.Chat, firstSide(hasCodeChat = false))
    }

    @Test
    fun aComputerWithoutTheChatAgentHasCodeAlone() {
        assertEquals(listOf(ChatSide.Chat, ChatSide.Code), sidesOf(knowsChat = true))
        assertEquals(listOf(ChatSide.Code), sidesOf(knowsChat = false))
    }

    @Test
    fun aLinuxHomeKeepsSlashesAndTheDayIsPadded() {
        val day = LocalDate.of(2026, 12, 24)
        assertEquals(
            "/home/me/OpenRho/Chats/2026-12-24-0f8c1d2e",
            chatFolder("/home/me", day, "0f8c1d2e-aaaa-bbbb-cccc-ddddeeeeffff"),
        )
        assertEquals(
            "/home/me/OpenRho/Chats/2026-01-05-0f8c1d2e",
            chatFolder("/home/me/", LocalDate.of(2026, 1, 5), "0f8c1d2e"),
        )
    }

    @Test
    fun aWindowsHomeKeepsItsBackslashes() {
        val day = LocalDate.of(2026, 12, 24)
        assertEquals(
            "C:\\Users\\me\\OpenRho\\Chats\\2026-12-24-0f8c1d2e",
            chatFolder("C:\\Users\\me", day, "0F8C1D2E-AAAA-BBBB-CCCC-DDDDEEEEFFFF"),
        )
        assertEquals(
            "C:\\Users\\me\\OpenRho\\Chats\\2026-12-24-0f8c1d2e",
            chatFolder("C:\\Users\\me\\", day, "0f8c1d2e"),
        )
    }

    @Test
    fun aHomeAtTheRootOfADriveOrTheFileSystemStillJoinsOnce() {
        val day = LocalDate.of(2026, 12, 24)
        assertEquals("/OpenRho/Chats/2026-12-24-0f8c1d2e", chatFolder("/", day, "0f8c1d2e"))
        assertEquals("C:\\OpenRho\\Chats\\2026-12-24-0f8c1d2e", chatFolder("C:\\", day, "0f8c1d2e"))
    }

    @Test
    fun eightLettersOrDigitsFromWhateverTheIdHolds() {
        val day = LocalDate.of(2026, 12, 24)
        assertEquals("2026-12-24-0f8c1d2e", chatName(day, "0f8c1d2e-aaaa-bbbb-cccc-ddddeeeeffff"))
        assertEquals("2026-12-24-abcdefgh", chatName(day, "ABCDEFGH"))
        assertEquals("2026-12-24-abc00000", chatName(day, "a-b-c"))
    }

    @Test
    fun aChatStartsInAHomeFolderOnly() {
        assertEquals("/home/me", chatHome("/home/me"))
        assertEquals("/Users/me/", chatHome("/Users/me/"))
        assertEquals("C:\\Users\\me", chatHome("C:\\Users\\me"))
        assertNull(chatHome("/home/me/code"))
        assertNull(chatHome("/srv/web"))
        assertNull(chatHome(null))
    }
}
