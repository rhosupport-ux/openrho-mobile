import Foundation
import PhoneModels

nonisolated extension OpenCodeServer {
  /// The phone itself, as one more server in the list. Nothing sent to it leaves the phone.
  static let thisPhone = OpenCodeServer(url: "phone://local", username: "", password: "", name: "This iPhone")
  var isThisPhone: Bool { url == Self.thisPhone.url }
}

/// Answers for the phone what a computer's server answers over the network: chats, history, runs, tool questions.
/// Chats are kept as one JSON file each in the app's own folder.
actor LocalServer {
  /// A running chat: takes the next message, answers in events. `PhoneChat.send` in the app.
  typealias Talk = @Sendable (_ text: String) -> AsyncThrowingStream<PhoneChatEvent, any Error>
  /// Makes the running chat for a session. The app decides the model, the tools and the opening words.
  typealias MakeTalk = @Sendable (_ model: OpenCodeModelRef?, _ history: [PhoneMessage], _ always: Set<String>, _ ask: @escaping PhoneChat.Ask) async throws -> Talk

  nonisolated struct Message: Codable, Sendable {
    nonisolated enum Body: Codable, Sendable {
      case person(String)
      case answer([Part])
    }
    nonisolated enum Part: Codable, Sendable {
      case text(String)
      case tool(OpenCodeToolCall)
    }
    var id: String
    var body: Body
    var failure: String? = nil
  }

  nonisolated struct Chat: Codable, Sendable {
    var session: OpenCodeSession
    var messages: [Message] = []
    /// Tools the person said "always" to, in this chat only.
    var always: Set<String> = []
  }

  static let project = OpenCodeProject(id: "this-phone", name: "This iPhone", directory: "/this-phone")

  private let folder: URL
  private let makeTalk: MakeTalk
  /// Read at the first question, not when the app starts.
  private lazy var chats: [String: Chat] = Self.read(folder)
  private var live: [String: Talk] = [:]
  private var runs: [String: Task<Void, Never>] = [:]
  /// Why the phone itself ended a run, for the chat to say.
  private var reasons: [String: String] = [:]
  private var questions: [String: (request: OpenCodePermissionRequest, answer: CheckedContinuation<ToolAnswer, Never>)] = [:]
  private var listeners: [UUID: AsyncThrowingStream<OpenCodeServerEvent, any Error>.Continuation] = [:]

  init(folder: URL, makeTalk: @escaping MakeTalk) {
    self.folder = folder
    self.makeTalk = makeTalk
  }

  private static func read(_ folder: URL) -> [String: Chat] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    var chats: [String: Chat] = [:]
    for file in files where file.pathExtension == "json" {
      guard let data = try? Data(contentsOf: file), let chat = try? JSONDecoder().decode(Chat.self, from: data) else { continue }
      chats[chat.session.id] = chat
    }
    return chats
  }

  // MARK: Chats

  func snapshot() -> OpenCodeHomeSnapshot {
    OpenCodeHomeSnapshot(projects: [Self.project], sessions: sessions(), activeSessionIDs: Set(runs.keys), defaultDirectory: Self.project.directory)
  }

  func sessions(matching query: String = "", archived: Bool = false) -> [OpenCodeSession] {
    chats.values.map(\.session)
      .filter { $0.isArchived == archived && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
      .sorted { $0.updatedAt > $1.updatedAt }
  }

  func isRunning(_ id: String) -> Bool { runs[id] != nil }

  func session(_ id: String) throws(OpenCodeClientError) -> OpenCodeSession { try chat(id).session }

  func create(_ id: String?) throws(OpenCodeClientError) -> OpenCodeSession {
    let id = id ?? "ses_" + UUID().uuidString.lowercased()
    if let known = chats[id] { return known.session }
    let session = OpenCodeSession(id: id, title: "New chat", projectID: Self.project.id, directory: Self.project.directory, updatedAt: Date())
    chats[id] = Chat(session: session)
    try save(id)
    tell(.sessionCreated(sessionID: id, parentID: nil))
    return session
  }

  func change(_ id: String, _ edit: @Sendable (inout OpenCodeSession) -> Void) throws(OpenCodeClientError) {
    var chat = try chat(id)
    edit(&chat.session)
    chats[id] = chat
    try save(id)
  }

  func rename(_ id: String, to title: String) throws(OpenCodeClientError) {
    try change(id) { $0.title = title }
    tell(.sessionRenamed(sessionID: id, title: title))
  }

  /// A changed model starts from the written history at the next message.
  func use(_ model: OpenCodeModelRef, in id: String) throws(OpenCodeClientError) {
    try change(id) { $0.model = model }
    live[id] = nil
  }

  func archive(_ id: String, _ archived: Bool) throws(OpenCodeClientError) {
    let now = Int64(Date().timeIntervalSince1970 * 1_000)
    try change(id) { $0.archivedMilliseconds = archived ? now : nil }
    tell(.sessionArchiveChanged(sessionID: id, isArchived: archived))
  }

  func delete(_ id: String) throws(OpenCodeClientError) {
    _ = stop(id)
    guard chats[id] != nil else { return }
    do { try FileManager.default.removeItem(at: file(id)) } catch CocoaError.fileNoSuchFile {
    } catch { throw OpenCodeClientError(message: "Couldn’t delete this chat") }
    chats[id] = nil
    live[id] = nil
    tell(.sessionDeleted(sessionID: id))
  }

  /// Everything of one chat, for another computer.
  func whole(_ id: String) throws(OpenCodeClientError) -> Chat { try chat(id) }

  /// The app tells the person something in the chat. The model never reads it.
  func note(_ id: String, _ text: String) throws(OpenCodeClientError) {
    var chat = try chat(id)
    chat.messages.append(Message(id: "msg_" + UUID().uuidString.lowercased(), body: .answer([]), failure: text))
    chats[id] = chat
    try save(id)
    tell(.messageInvalidated(sessionID: id))
  }

  func transcript(_ id: String, limit: Int) throws(OpenCodeClientError) -> [OpenCodeTranscriptItem] {
    try chat(id).messages.suffix(limit).flatMap(\.items)
  }

  func message(_ messageID: String, in id: String) throws(OpenCodeClientError) -> [OpenCodeTranscriptItem] {
    try chat(id).messages.first { $0.id == messageID }?.items ?? []
  }

  /// The answer to `messageID`, or nil while it runs.
  func reply(to messageID: String, in id: String) throws(OpenCodeClientError) -> String? {
    let messages = try chat(id).messages
    guard runs[id] == nil, let index = messages.firstIndex(where: { $0.id == messageID }) else { return nil }
    return messages[(index + 1)...].last?.words
  }

  // MARK: A run

  /// Takes the message and returns; the answer comes as events. Sending the same message twice changes nothing.
  func send(_ text: String, id messageID: String, to id: String) throws(OpenCodeClientError) {
    var chat = try chat(id)
    guard !chat.messages.contains(where: { $0.id == messageID }) else { return }
    guard runs[id] == nil else { throw OpenCodeClientError(message: "Still answering. Stop it first, or wait.") }
    // One model fits in a phone's memory, and one answer at a time.
    guard runs.isEmpty else { throw OpenCodeClientError(message: "This iPhone is still answering in another chat. Stop that one first, or wait.") }
    let history = chat.messages.flatMap(\.history)
    if chat.messages.isEmpty { chat.session.title = String(text.prefix(60)) }
    chat.messages.append(Message(id: messageID, body: .person(text)))
    chat.session.updatedAt = Date()
    chats[id] = chat
    try save(id)
    tell(.sessionRenamed(sessionID: id, title: chat.session.title))
    tell(.inputQueueChanged(sessionID: id, inputID: messageID))
    let model = chat.session.model
    runs[id] = Task { await self.run(text, in: id, model: model, history: history) }
  }

  private func run(_ text: String, in id: String, model: OpenCodeModelRef?, history: [PhoneMessage]) async {
    let answerID = "msg_" + UUID().uuidString.lowercased()
    var parts: [Message.Part] = []
    var failure: String?
    // The package reports the whole answer each time; after a tool, the text of a new part starts where the last one ended.
    var written = "", closed = 0
    tell(.executionStarted(sessionID: id))
    show([.stepStarted(messageID: answerID)], in: id)
    do {
      let talk: Talk
      if let ready = live[id] { talk = ready } else {
        // The model before this one leaves the memory first.
        live = [:]
        talk = try await makeTalk(model, history, chats[id]?.always ?? []) { question in await self.ask(question, in: id, messageID: answerID) }
        live[id] = talk
      }
      for try await event in talk(text) {
        switch event {
        case let .text(all):
          let ordinal = parts.count { if case .text = $0 { true } else { false } }
          let part = String(all.dropFirst(closed))
          if written.isEmpty, !part.isEmpty { show([.textStarted(messageID: answerID, ordinal: ordinal)], in: id) }
          if part.count > written.count {
            show([.textDelta(messageID: answerID, ordinal: ordinal, delta: String(part.dropFirst(written.count)), accumulatedText: part)], in: id)
          }
          written = part
        case let .toolStarted(name, arguments):
          closed += written.count
          closeText(&written, into: &parts, answerID, id)
          let call = OpenCodeToolCall(callID: "call_\(parts.count)", messageID: answerID, name: name, status: .running, input: Self.json(arguments), output: [], error: nil, metadata: [:], startedAt: Date())
          parts.append(.tool(call))
          show([.toolInputStarted(messageID: answerID, toolID: call.callID, name: name), .toolCalled(messageID: answerID, toolID: call.callID, input: call.input)], in: id)
        case let .toolFinished(_, output):
          guard case var .tool(call)? = parts.last else { continue }
          call.status = .completed
          call.output = [output]
          call.completedAt = Date()
          parts[parts.count - 1] = .tool(call)
          show([.toolSucceeded(messageID: answerID, toolID: call.callID, output: call.output, metadata: [:])], in: id)
        case .toolRefused, .finished:
          break
        }
      }
      // A stopped stream ends like a finished one. The model then holds half an answer: start it from the written history next time.
      try Task.checkCancellation()
    } catch is CancellationError {
      live[id] = nil
    } catch PhoneChatError.noAnswer {
      failure = "The model stopped before it answered. Say it in other words, or pick a bigger model."
    } catch let error as OpenCodeClientError {
      failure = error.message
    } catch {
      live[id] = nil
      failure = "The model on this iPhone stopped. Send the message again, or pick a smaller model."
    }
    if let reason = reasons.removeValue(forKey: id) { failure = reason }
    closeText(&written, into: &parts, answerID, id)
    if case var .tool(call)? = parts.last, call.status == .running {
      call.status = .error
      call.error = "Stopped"
      call.completedAt = Date()
      parts[parts.count - 1] = .tool(call)
      show([.toolFailed(messageID: answerID, toolID: call.callID, error: "Stopped", errorType: nil, output: [], metadata: [:])], in: id)
    }
    finish(id, Message(id: answerID, body: .answer(parts), failure: failure))
  }

  private func closeText(_ written: inout String, into parts: inout [Message.Part], _ answerID: String, _ id: String) {
    guard !written.isEmpty else { return }
    let ordinal = parts.count { if case .text = $0 { true } else { false } }
    parts.append(.text(written))
    show([.textEnded(messageID: answerID, ordinal: ordinal, text: written)], in: id)
    written = ""
  }

  private func finish(_ id: String, _ answer: Message) {
    runs[id] = nil
    guard chats[id] != nil else { return }
    chats[id]?.messages.append(answer)
    chats[id]?.session.updatedAt = Date()
    chats[id]?.session.idleMilliseconds = Int64(Date().timeIntervalSince1970 * 1_000)
    try? save(id)
    show([.stepEnded(messageID: answer.id)], in: id)
    tell(.messageInvalidated(sessionID: id))
    tell(.executionEnded(sessionID: id))
  }

  func stop(_ id: String) -> Bool {
    for (key, open) in questions where open.request.sessionID == id {
      questions[key] = nil
      open.answer.resume(returning: .no)
    }
    guard let run = runs[id] else { return false }
    run.cancel()
    return true
  }

  /// iOS takes the graphics chip away from an app that isn't on screen, so a running answer can't go on there.
  func leftTheScreen() {
    for id in runs.keys {
      reasons[id] = "The answer stopped when you left the app. A model on the iPhone can only answer while the app is open."
      _ = stop(id)
    }
  }

  /// Lets go of the model in memory, before its file is deleted or another one is chosen.
  func letGo() { live = [:] }

  /// Frees the memory for the mail's model, unless a chat is answering right now.
  func makeRoom() -> Bool {
    guard runs.isEmpty else { return false }
    live = [:]
    return true
  }

  /// Other tools are on. An “always” was said to a tool by its name, and that name may be another tool’s now.
  func toolsChanged() {
    live = [:]
    for (id, chat) in chats where !chat.always.isEmpty {
      chats[id]?.always = []
      try? save(id)
    }
  }

  // MARK: May this tool run?

  private func ask(_ question: ToolQuestion, in id: String, messageID: String) async -> ToolAnswer {
    let request = OpenCodePermissionRequest(id: "per_" + UUID().uuidString.lowercased(), sessionID: id, action: question.tool, resources: [question.argumentsJSON], save: [question.tool])
    return await withCheckedContinuation { answer in
      questions[request.id] = (request, answer)
      tell(.attentionChanged(askedSessionID: id))
    }
  }

  func openQuestions(in ids: [String]) -> [OpenCodePermissionRequest] {
    questions.values.map(\.request).filter { ids.contains($0.sessionID) }
  }

  func answer(_ requestID: String, _ reply: OpenCodePermissionReply) throws(OpenCodeClientError) {
    guard let open = questions.removeValue(forKey: requestID) else {
      throw OpenCodeClientError(message: "This question was already answered", requestSettled: true)
    }
    if case .always = reply {
      chats[open.request.sessionID]?.always.insert(open.request.action)
      try? save(open.request.sessionID)  // The yes counts now even if the disk is full.
    }
    let answer: ToolAnswer = switch reply { case .once: .yes; case .always: .always; case .reject: .no }
    open.answer.resume(returning: answer)
    tell(.attentionChanged(askedSessionID: nil))
  }

  // MARK: Events

  nonisolated func events() -> AsyncThrowingStream<OpenCodeServerEvent, any Error> {
    AsyncThrowingStream { continuation in
      let id = UUID()
      continuation.onTermination = { _ in Task { await self.forget(id) } }
      Task { await self.listen(id, continuation) }
    }
  }

  private func listen(_ id: UUID, _ listener: AsyncThrowingStream<OpenCodeServerEvent, any Error>.Continuation) {
    listeners[id] = listener
    listener.yield(.connected)
  }

  private func forget(_ id: UUID) { listeners[id] = nil }
  private func tell(_ event: OpenCodeServerEvent) { for listener in listeners.values { listener.yield(event) } }
  private func show(_ events: [OpenCodeLiveContentEvent], in id: String) { tell(.contentBatch(sessionID: id, events: events)) }

  // MARK: Files

  private func chat(_ id: String) throws(OpenCodeClientError) -> Chat {
    guard let chat = chats[id] else { throw OpenCodeClientError(message: "This chat is gone", statusCode: 404) }
    return chat
  }

  /// The identifier can come from outside (a link), so it never becomes a path as it is.
  private func file(_ id: String) -> URL {
    folder.appending(path: Data(id.utf8).map { String(format: "%02x", $0) }.joined() + ".json")
  }

  private func save(_ id: String) throws(OpenCodeClientError) {
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try JSONEncoder().encode(chats[id]).write(to: file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch { throw OpenCodeClientError(message: "Couldn’t save this chat on the iPhone") }
  }

  private static func json(_ text: String) -> OpenCodeJSONValue {
    (try? JSONDecoder().decode(OpenCodeJSONValue.self, from: Data(text.utf8))) ?? .string(text)
  }
}

nonisolated extension LocalServer.Message {
  /// The same rows and identifiers `OpenCodeClient.transcriptItems` makes, so live rows settle into these.
  var items: [OpenCodeTranscriptItem] {
    switch body {
    case let .person(text):
      return [.userText(id: id, text: text)]
    case let .answer(parts):
      var ordinal = 0
      var items: [OpenCodeTranscriptItem] = parts.map { part in
        switch part {
        case let .text(text):
          defer { ordinal += 1 }
          return .assistantMarkdown(id: "\(id)-text-\(ordinal)", blocks: OpenCodeMarkdownBlock.blocks(from: text))
        case let .tool(call):
          return .tool(id: "\(id)-tool-\(call.callID)", call: call)
        }
      }
      if let failure { items.append(.notice(id: "\(id)-error", text: failure, isError: true)) }
      return items
    }
  }

  var words: String {
    switch body {
    case let .person(text): text
    case let .answer(parts): parts.compactMap { if case let .text(text) = $0 { text } else { nil } }.joined(separator: "\n\n")
    }
  }

  /// What the model is told again when the chat is reopened. A tool call that didn't finish is left out.
  var history: [PhoneMessage] {
    switch body {
    case let .person(text): [.person(text)]
    case let .answer(parts):
      parts.compactMap { part in
        switch part {
        case let .text(text): .model(text)
        case let .tool(call):
          call.status == .completed ? .tool(name: call.name, argumentsJSON: call.input.phoneText, output: call.output.joined(separator: "\n")) : nil
        }
      }
    }
  }
}

nonisolated private extension OpenCodeJSONValue {
  var phoneText: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
}
