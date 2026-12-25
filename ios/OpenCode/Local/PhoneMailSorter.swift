import Foundation
import PhoneMail
import PhoneModels

/// The model that sorts the mail: each mail alone, without tools and without what was said before.
/// It stays in memory from the first mail of a look to the last.
actor PhoneMailSorter {
  struct Loaded: Sendable {
    var model: LoadedPhoneModel
    var prefill: String
    /// It works on the graphics chip, which iOS takes away when the app leaves the screen.
    var stopsOffScreen: Bool
  }

  private let load: @Sendable () async throws -> Loaded?
  private var loaded: Loaded?
  private var running: Task<String, any Error>?

  init(load: @escaping @Sendable () async throws -> Loaded?) { self.load = load }

  /// Nil when no model file is on this iPhone.
  func judge(_ mail: String) async throws -> String? {
    if loaded == nil { loaded = try await load() }
    guard let loaded else { return nil }
    let task = Task {
      let chat = try PhoneChat(model: loaded.model, instructions: MailJudge.instructions, prefill: loaded.prefill + MailJudge.begun, ask: { _ in .no })
      var answer = ""
      for try await event in chat.send(MailJudge.question(mail) + MailJudge.form, temperature: 0) {
        if case let .text(text) = event { answer = text }
      }
      // A stopped answer ends early and without an error; half a line isn't one.
      try Task.checkCancellation()
      return MailJudge.begun + answer
    }
    running = task
    defer { running = nil }
    do {
      return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    } catch is CancellationError {
      // Stopped from here, not by who asked: the book then keeps the rest for the next look.
      try Task.checkCancellation()
      throw PhoneChatError.noAnswer
    }
  }

  /// Another one needs the memory, or the look is over.
  func letGo() {
    running?.cancel()
    loaded = nil
  }

  func leftTheScreen() { if loaded?.stopsOffScreen == true { letGo() } }
}
