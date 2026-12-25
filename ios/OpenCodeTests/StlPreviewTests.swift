import Foundation
import Testing
@testable import OpenCode

/// A 3D print file in the file viewer: which files turn, how one is handed to the page, what the page may say.
struct StlPreviewTests {
  @Test @MainActor func aPrintFileIsADocumentThatTurns() {
    #expect(AgentFileReference.Kind(fileName: "mug.stl") == .document)
    #expect(StlPreview.canShow(URL(filePath: "/tmp/mug.STL")))
    #expect(!StlPreview.canShow(URL(filePath: "/tmp/mug.step")))
    #expect(Bundle.main.url(forResource: "stl-viewer", withExtension: "html") != nil)
  }

  @Test func theFileIsHandedOverWholeOrNotAtAll() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "stl-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "mug.stl")
    try Data([0, 1, 255]).write(to: file)
    #expect(await StlPreview.script(for: file) == "window.showStl('AAH/'); true")
    #expect(await StlPreview.script(for: folder.appending(path: "gone.stl")) == nil)
    let large = folder.appending(path: "large.stl")
    try Data().write(to: large)
    let handle = try FileHandle(forWritingTo: large)
    try handle.truncate(atOffset: UInt64(StlPreview.largestFile) + 1)
    try handle.close()
    #expect(await StlPreview.script(for: large) == nil)
  }

  @Test func onlyThePagesOwnWordsCount() {
    #expect(StlMessage(#"{"t":"ready"}"#) == .ready)
    #expect(StlMessage(#"{"t":"shown","size":[80,100,90],"triangles":12}"#) == .shown)
    #expect(StlMessage(#"{"t":"failed"}"#) == .failed)
    #expect(StlMessage("hello") == nil)
    #expect(StlMessage(3) == nil)
  }
}
