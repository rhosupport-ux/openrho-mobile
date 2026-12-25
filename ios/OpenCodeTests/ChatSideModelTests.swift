import Foundation
import Testing
@testable import OpenCode

/// The desktop's chat-side-model.ts tests, ported: which side a chat is on, which sides a
/// computer has, and the folder a Chat chat keeps.
struct ChatSideModelTests {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }

  private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: year, month: month, day: day).date!
  }

  @Test func onlyTheChatAgentIsTheChatSide() {
    #expect(ChatSideModel.side(of: "chat") == .chat)
    #expect(ChatSideModel.side(of: "build") == .code)
    #expect(ChatSideModel.side(of: "plan") == .code)
    #expect(ChatSideModel.side(of: nil) == .code)
  }

  @Test func theFirstLookIsCodeOnlyWhenACodeChatExists() {
    #expect(ChatSideModel.firstSide(hasCodeChat: true) == .code)
    #expect(ChatSideModel.firstSide(hasCodeChat: false) == .chat)
  }

  @Test func aComputerWithoutTheChatAgentHasCodeAlone() {
    #expect(ChatSideModel.sides(knowsChat: true) == [.chat, .code])
    #expect(ChatSideModel.sides(knowsChat: false) == [.code])
  }

  @Test func aLinuxHomeKeepsSlashesAndTheDayIsPadded() {
    let when = day(2026, 12, 24)
    #expect(
      ChatSideModel.chatFolder(home: "/home/me", day: when, id: "0f8c1d2e-aaaa-bbbb-cccc-ddddeeeeffff", calendar: calendar)
        == "/home/me/OpenRho/Chats/2026-12-24-0f8c1d2e"
    )
    #expect(
      ChatSideModel.chatFolder(home: "/home/me/", day: day(2026, 1, 5), id: "0f8c1d2e", calendar: calendar)
        == "/home/me/OpenRho/Chats/2026-01-05-0f8c1d2e"
    )
  }

  @Test func aWindowsHomeKeepsItsBackslashes() {
    let when = day(2026, 12, 24)
    #expect(
      ChatSideModel.chatFolder(home: "C:\\Users\\me", day: when, id: "0F8C1D2E-AAAA-BBBB-CCCC-DDDDEEEEFFFF", calendar: calendar)
        == "C:\\Users\\me\\OpenRho\\Chats\\2026-12-24-0f8c1d2e"
    )
    #expect(
      ChatSideModel.chatFolder(home: "C:\\Users\\me\\", day: when, id: "0f8c1d2e", calendar: calendar)
        == "C:\\Users\\me\\OpenRho\\Chats\\2026-12-24-0f8c1d2e"
    )
  }

  @Test func aHomeAtTheRootOfADriveOrTheFileSystemStillJoinsOnce() {
    let when = day(2026, 12, 24)
    #expect(ChatSideModel.chatFolder(home: "/", day: when, id: "0f8c1d2e", calendar: calendar) == "/OpenRho/Chats/2026-12-24-0f8c1d2e")
    #expect(ChatSideModel.chatFolder(home: "C:\\", day: when, id: "0f8c1d2e", calendar: calendar) == "C:\\OpenRho\\Chats\\2026-12-24-0f8c1d2e")
  }

  @Test func eightLettersOrDigitsFromWhateverTheIdHolds() {
    let when = day(2026, 12, 24)
    #expect(ChatSideModel.chatName(day: when, id: "0f8c1d2e-aaaa-bbbb-cccc-ddddeeeeffff", calendar: calendar) == "2026-12-24-0f8c1d2e")
    #expect(ChatSideModel.chatName(day: when, id: "ABCDEFGH", calendar: calendar) == "2026-12-24-abcdefgh")
    #expect(ChatSideModel.chatName(day: when, id: "a-b-c", calendar: calendar) == "2026-12-24-abc00000")
  }

  @Test func aChatStartsInAHomeFolderOnly() {
    #expect(ChatSideModel.chatHome("/home/me") == "/home/me")
    #expect(ChatSideModel.chatHome("/Users/me/") == "/Users/me/")
    #expect(ChatSideModel.chatHome("C:\\Users\\me") == "C:\\Users\\me")
    #expect(ChatSideModel.chatHome("/home/me/code") == nil)
    #expect(ChatSideModel.chatHome("/srv/web") == nil)
    #expect(ChatSideModel.chatHome(nil) == nil)
  }
}
