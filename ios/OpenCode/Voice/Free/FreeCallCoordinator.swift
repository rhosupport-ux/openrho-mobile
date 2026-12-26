import Dependencies
import Foundation
import Synchronization

/// What the session writes and does while a free call is on it, in order. The reducer puts it in; the call says it.
nonisolated final class FreeCallFeed: Sendable {
  private let sink = Mutex<AsyncStream<[OpenCodeLiveContentEvent]>.Continuation?>(nil)

  func open() -> AsyncStream<[OpenCodeLiveContentEvent]> {
    let (stream, continuation) = AsyncStream<[OpenCodeLiveContentEvent]>.makeStream()
    sink.withLock {
      $0?.finish()
      $0 = continuation
    }
    return stream
  }

  func send(_ events: [OpenCodeLiveContentEvent]) {
    sink.withLock { _ = $0?.yield(events) }
  }
}

/// A call without a voice model: this device hears (`FreeCallEars`) and speaks (`FreeCallMouth`), and the session's
/// own model answers. A pause ends the person's turn, the turn goes to the session as a delegation, and its reply is
/// said sentence by sentence as it is written. Talking over it, or a tap, stops it.
actor FreeCallCoordinator {
  struct Timing: Equatable, Sendable {
    /// Without a new word for this long, the turn is over.
    var pause: Duration = .milliseconds(1_200)
    /// Sound still coming in holds the turn open for a word the ears haven't caught up with, up to this long.
    var longestPause: Duration = .seconds(4)
    var stillLoud: Duration = .milliseconds(600)
    var settle: Duration = .milliseconds(1_200)
    /// While the session works and nobody speaks: a first short line, a second, then one now and then.
    var progress: [Duration] = [.seconds(6), .seconds(25), .seconds(60)]
    var quiet: Duration = .seconds(4)
  }

  private struct Part {
    var text = ""
    var said = 0
    var isOver = false
    /// Cut off by the person: the rest of it isn't said.
    var isSilenced = false
  }

  private struct Line {
    let text: String
    let itemID: String
  }

  private struct Delegation {
    let callID: String
    let since: ContinuousClock.Instant
    /// Parts written before the request aren't part of its reply.
    let firstPart: Int
    var lines = 0
    var lastLine: ContinuousClock.Instant
  }

  private let clock: VoiceCallClock
  private let timing: Timing
  private let ears: FreeCallEars
  private let mouth: FreeCallMouth
  private let voice: @Sendable () -> String

  private var audio: VoiceAudioSession?
  private var hearing: FreeCallEars.Hearing?
  private var continuation: AsyncThrowingStream<VoiceCallEvent, any Error>.Continuation?
  private var tasks: [Task<Void, Never>] = []
  private var turnTask: Task<Void, Never>?
  private var progressTask: Task<Void, Never>?
  private var speakTask: Task<Void, Never>?
  private(set) var isFinished = false

  // Hearing.
  private var finals: [String] = []
  private var partial = ""
  private var lastWordAt: ContinuousClock.Instant?
  private var lastLoudAt: ContinuousClock.Instant?
  private var noiseFloor: Double?
  private var turns = 0
  private var isSettling = false
  /// What was already taken as a turn before its final words came.
  private var takenEarly: String?
  /// These words began while the call was speaking: they may be the call hearing itself.
  private var beganOverSpeech = false
  private var cutOffSpeech = false

  // Speaking.
  private var queue: [Line] = []
  private var isRendering = false
  private var isPlaying = false
  private var saidLines: [(text: String, milliseconds: Double)] = []
  private var lastSpokeAt: ContinuousClock.Instant?
  private var items = 0

  // The session's work.
  private var delegations: [Delegation] = []
  private var parts: [String: Part] = [:]
  private var partOrder: [String] = []
  private var toolNames: [String: String] = [:]
  private var running: [(id: String, activity: String?)] = []
  /// The person said stop: nothing more of this answer is said.
  private var isHushed = false

  init(
    ears: FreeCallEars, mouth: FreeCallMouth, voice: @escaping @Sendable () -> String,
    timing: Timing = Timing(), clock: VoiceCallClock = .live
  ) {
    self.ears = ears
    self.mouth = mouth
    self.voice = voice
    self.timing = timing
    self.clock = clock
  }

  func start(
    atEar: Bool, audio audioClient: VoiceAudioClient, content: AsyncStream<[OpenCodeLiveContentEvent]>
  ) async throws -> AsyncThrowingStream<VoiceCallEvent, any Error> {
    let audio = try await audioClient.start(atEar: atEar)
    self.audio = audio
    let hearing: FreeCallEars.Hearing
    do {
      hearing = try await ears.open()
      try Task.checkCancellation()
      guard !isFinished else { throw CancellationError() }
    } catch {
      await finish(error: nil)
      throw error
    }
    self.hearing = hearing
    let (stream, continuation) = AsyncThrowingStream<VoiceCallEvent, any Error>.makeStream()
    self.continuation = continuation
    continuation.onTermination = { [weak self] _ in Task { await self?.finish(error: nil) } }
    await audio.noteConnected()
    continuation.yield(.connected)
    tasks = [
      Task { [weak self] in
        for await chunk in audio.capture {
          await self?.note(chunk)
          await hearing.hear(chunk)
        }
      },
      Task { [weak self] in
        do {
          for try await heard in hearing.heard { await self?.take(heard) }
        } catch {
          await self?.finish(error: error)
        }
      },
      Task { [weak self] in
        for await event in audio.events { await self?.take(event) }
      },
      Task { [weak self] in
        for await events in content { await self?.take(events) }
      },
    ]
    return stream
  }

  func end() async { await finish(error: nil) }

  func setMuted(_ muted: Bool) async { await audio?.setMuted(muted) }

  func setAtEar(_ atEar: Bool) async { await audio?.setAtEar(atEar) }

  /// A tap: whatever is being said stops, and the call listens.
  func hush() async {
    guard isSpeaking else { return }
    await cutOff()
  }

  // MARK: Hearing

  private func note(_ chunk: Data) {
    let level = Self.level(chunk)
    let floor = min(max((noiseFloor ?? level) * 1.01, 1), level)
    noiseFloor = floor
    if level > max(260, floor * 3) { lastLoudAt = clock.now() }
  }

  private static func level(_ chunk: Data) -> Double {
    let count = chunk.count / 2
    guard count > 0 else { return 0 }
    let sum = chunk.withUnsafeBytes { raw in
      raw.bindMemory(to: Int16.self).reduce(0.0) { $0 + Double(Int16(littleEndian: $1)) * Double(Int16(littleEndian: $1)) }
    }
    return (sum / Double(count)).squareRoot()
  }

  private func take(_ heard: FreeCallEars.Heard) async {
    guard !isFinished else { return }
    let text = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
    let letters = FreeCallText.letters(text)
    if letters.isEmpty {
      if heard.isFinal { partial = "" }
      return
    }
    // The final form of words that were already taken as a turn.
    if let takenEarly, takenEarly.hasPrefix(letters) || letters.hasPrefix(takenEarly) {
      if heard.isFinal { self.takenEarly = nil }
      return
    }
    if finals.isEmpty, partial.isEmpty { beganOverSpeech = isSpeaking }
    if beganOverSpeech, !cutOffSpeech, isEcho(text) {
      if heard.isFinal {
        partial = ""
        beganOverSpeech = false
      }
      return
    }
    let isNew = FreeCallText.letters(partial) != letters
    if heard.isFinal {
      finals.append(text)
      partial = ""
    } else {
      partial = text
    }
    if isSpeaking, isMeant(text) {
      cutOffSpeech = true
      await cutOff()
    }
    guard isNew, !(isSettling && heard.isFinal) else { return }
    lastWordAt = clock.now()
    waitForPause()
  }

  /// The call's own voice, back through the microphone.
  private func isEcho(_ text: String) -> Bool {
    let words = FreeCallText.words(text)
    let own = Set(saidLines.suffix(4).flatMap { FreeCallText.words($0.text) })
    guard !words.isEmpty, !own.isEmpty else { return false }
    return Double(words.count { own.contains($0) }) / Double(words.count) >= 0.7
  }

  /// "Mhm" while listening isn't an interruption.
  private func isMeant(_ text: String) -> Bool {
    FreeCallText.words(text).contains { !Self.listeningSounds.contains($0) }
  }

  private static let listeningSounds: Set = ["uh", "um", "mm", "hm", "hmm", "mhm", "yeah", "yes", "ok", "okay", "right", "ah", "oh"]
  private static let stopWords: Set = ["stop", "wait", "quiet", "enough", "pause"]
  private static let stopFillers: Set = ["ok", "okay", "please", "be", "thanks", "thank", "you", "that's", "now", "hey", "no"]
  private static let goodbyes: Set = ["goodbye", "bye bye", "hang up", "end call", "end the call"]

  private func waitForPause() {
    turnTask?.cancel()
    turnTask = Task { [weak self] in await self?.endTurnAfterPause() }
  }

  private func endTurnAfterPause() async {
    while true {
      guard let lastWordAt, !Task.isCancelled else { return }
      let now = clock.now()
      let due = max(lastWordAt + timing.pause, min((lastLoudAt ?? lastWordAt) + timing.stillLoud, lastWordAt + timing.longestPause))
      if now >= due { break }
      do { try await clock.sleep(until: due) } catch { return }
    }
    guard !isFinished, !isSettling else { return }
    if !partial.isEmpty, let hearing {
      isSettling = true
      let settled = Task { await hearing.settle() }
      let deadline = clock.deadline(after: timing.settle)
      while !partial.isEmpty, clock.now() < deadline {
        do { try await clock.sleep(until: clock.deadline(after: .milliseconds(60))) } catch { break }
      }
      isSettling = false
      // New words began a new pause; that one ends the turn.
      guard !Task.isCancelled, !isFinished else { return }
      if !partial.isEmpty {
        settled.cancel()
        takenEarly = FreeCallText.letters(partial)
      }
    }
    takeTurn()
  }

  private func takeTurn() {
    let text = (finals + [partial]).filter { !$0.isEmpty }.joined(separator: " ")
    let wasCutOff = cutOffSpeech
    let wasOver = beganOverSpeech
    finals = []
    partial = ""
    lastWordAt = nil
    cutOffSpeech = false
    beganOverSpeech = false
    let words = FreeCallText.words(text)
    guard !words.isEmpty else { return }
    if wasOver, !wasCutOff, !isMeant(text) { return }
    turns += 1
    let id = "free-\(turns)"
    if wasCutOff, words.contains(where: Self.stopWords.contains),
       words.allSatisfy({ Self.stopWords.contains($0) || Self.stopFillers.contains($0) }) {
      isHushed = true
      return
    }
    isHushed = false
    continuation?.yield(.userTranscript(itemID: id, text: text, final: true))
    if Self.goodbyes.contains(words.joined(separator: " ")) {
      say("Bye.")
      continuation?.yield(.functionCall(callID: id, name: "end_voice_session", arguments: .object([:])))
      return
    }
    let now = clock.now()
    delegations.append(Delegation(callID: id, since: now, firstPart: partOrder.count, lastLine: now))
    continuation?.yield(.functionCall(callID: id, name: "delegate", arguments: .object(["text": .string(text)])))
    keepCompany()
  }

  // MARK: The session's reply

  private func take(_ events: [OpenCodeLiveContentEvent]) {
    guard !isFinished else { return }
    for event in events {
      switch event {
      case let .textDelta(message, ordinal, delta, accumulated):
        write("\(message)-\(ordinal)") { $0.text = accumulated ?? $0.text + delta }
      case let .textEnded(message, ordinal, text):
        write("\(message)-\(ordinal)") {
          if !text.isEmpty { $0.text = text }
          $0.isOver = true
        }
      case let .toolInputStarted(_, id, name):
        toolNames[id] = name
        run(id, name, nil)
      case let .toolCalled(_, id, input):
        run(id, toolNames[id] ?? "tool", input)
      case let .toolSucceeded(_, id, _, _), let .toolFailed(_, id, _, _, _, _):
        toolNames[id] = nil
        running.removeAll { $0.id == id }
      default:
        break
      }
    }
  }

  private func run(_ id: String, _ name: String, _ input: OpenCodeJSONValue?) {
    let activity = VoiceSessionDelegator.toolCaption(name: name, input: input).flatMap(VoiceProgressLine.activity(caption:))
    running.removeAll { $0.id == id }
    running.append((id, activity))
  }

  /// Only text written while a request is out is this call's to say.
  private func write(_ key: String, _ change: (inout Part) -> Void) {
    if parts[key] == nil {
      guard !delegations.isEmpty else { return }
      parts[key] = Part()
      partOrder.append(key)
    }
    change(&parts[key]!)
    speak(key)
  }

  private func speak(_ key: String) {
    guard var part = parts[key], !part.isSilenced, !isHushed else { return }
    let next = FreeCallText.next(in: part.text, from: part.said, ended: part.isOver)
    part.said = next.offset
    parts[key] = part
    for piece in next.pieces { say(piece) }
  }

  func completeFunction(callID: String, output: String) {
    guard let index = delegations.firstIndex(where: { $0.callID == callID }) else { return }
    let firstPart = delegations[0].firstPart
    delegations.remove(at: index)
    defer {
      if delegations.isEmpty {
        progressTask?.cancel()
        progressTask = nil
        running = []
        toolNames = [:]
        for key in partOrder.dropLast(8) { parts[key] = nil }
        partOrder = partOrder.suffix(8)
      }
    }
    guard !isHushed else { return }
    var reply = output
    if reply.hasPrefix("[COMPLETE]") { reply = String(reply.dropFirst("[COMPLETE]".count)) }
    reply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
    let letters = FreeCallText.letters(reply)
    guard !letters.isEmpty else { return }
    // Only what no part has said is left to say. A stream with a gap in it
    // must never make the call tell the whole story again.
    var heard: [String: Int] = [:]
    for key in partOrder.dropFirst(firstPart) {
      guard let part = parts[key] else { continue }
      for piece in FreeCallText.pieces(of: String(decoding: part.text.utf8.prefix(part.said), as: UTF8.self)) {
        heard[FreeCallText.letters(piece), default: 0] += 1
      }
    }
    for piece in FreeCallText.pieces(of: reply) {
      let said = FreeCallText.letters(piece)
      if let count = heard[said], count > 0 { heard[said] = count - 1 } else { say(piece) }
    }
    // What the reply holds is now said: a late end of a part says only what is new.
    for key in partOrder {
      parts[key]?.said = parts[key]?.text.utf8.count ?? 0
      if delegations.isEmpty { parts[key]?.isSilenced = true }
    }
  }

  func closeDelegation(callID: String) {
    completeFunction(callID: callID, output: "")
  }

  func announce(_ text: String) {
    for piece in FreeCallText.pieces(of: text) { say(piece) }
  }

  /// One short line now and then while the session works, never over anyone.
  private func keepCompany() {
    progressTask?.cancel()
    progressTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let due = await self?.nextLineDue() else { return }
        do { try await self?.sleep(until: due) } catch { return }
        await self?.sayProgress()
      }
    }
  }

  private func sleep(until deadline: ContinuousClock.Instant) async throws { try await clock.sleep(until: deadline) }

  private func nextLineDue() -> ContinuousClock.Instant? {
    guard let latest = delegations.last, !isFinished else { return nil }
    let now = clock.now()
    let wait = timing.progress[min(latest.lines, timing.progress.count - 1)]
    var due = latest.lastLine + wait
    for spoke in [lastSpokeAt, lastWordAt].compactMap(\.self) { due = max(due, spoke + timing.quiet) }
    if isSpeaking || lastWordAt != nil { due = max(due, now + timing.quiet) }
    return max(due, now + .milliseconds(50))
  }

  private func sayProgress() {
    guard let latest = delegations.last, !isSpeaking, lastWordAt == nil, !isHushed else { return }
    let now = clock.now()
    if let lastSpokeAt, now < lastSpokeAt + timing.quiet { return }
    guard now >= latest.lastLine + timing.progress[min(latest.lines, timing.progress.count - 1)] else { return }
    let activity = running.last(where: { $0.activity != nil })?.activity ?? nil
    let line = activity.map { "Still on it: \($0)." } ?? (latest.lines == 0 ? "One moment, I’m on it." : "Still working on it.")
    delegations[delegations.count - 1].lines += 1
    delegations[delegations.count - 1].lastLine = now
    say(line)
  }

  // MARK: Speaking

  private var isSpeaking: Bool { isPlaying || isRendering || !queue.isEmpty }

  private func say(_ text: String) {
    guard !isFinished else { return }
    if !isSpeaking {
      items += 1
      saidLines = []
    }
    queue.append(Line(text: text, itemID: "free-reply-\(items)"))
    guard speakTask == nil else { return }
    speakTask = Task { [weak self] in await self?.speakQueue() }
  }

  private func speakQueue() async {
    while !queue.isEmpty, !Task.isCancelled, !isFinished {
      let line = queue.removeFirst()
      isRendering = true
      let sound = await mouth.render(line.text, voice())
      guard !Task.isCancelled, !isFinished else { return }
      isRendering = false
      continuation?.yield(.assistantDelta(itemID: line.itemID, delta: saidLines.isEmpty ? line.text : " " + line.text))
      saidLines.append((line.text, Double(sound.count / 2) / PCM.sampleRate * 1_000))
      guard !sound.isEmpty else { continue }
      isPlaying = true
      // Small pieces, as a voice service sends them, keep the orb moving with the voice.
      var offset = 0
      while offset < sound.count {
        let end = min(sound.count, offset + PCM.chunkFrames * 2)
        await audio?.enqueue(sound.subdata(in: offset..<end), line.itemID)
        guard !Task.isCancelled else { return }
        offset = end
      }
    }
    speakTask = nil
    if !isPlaying { finishSpeaking() }
  }

  private func finishSpeaking() {
    guard !saidLines.isEmpty else { return }
    lastSpokeAt = clock.now()
    continuation?.yield(.assistantDone(itemID: "free-reply-\(items)", text: saidLines.map(\.text).joined(separator: " ")))
    continuation?.yield(.assistantPlaybackFinished)
    saidLines = []
  }

  private func cutOff() async {
    speakTask?.cancel()
    speakTask = nil
    queue = []
    isRendering = false
    isPlaying = false
    for key in partOrder { parts[key]?.isSilenced = true }
    let lines = saidLines
    saidLines = []
    lastSpokeAt = clock.now()
    let item = items
    continuation?.yield(.userSpeechStarted)
    let heard = Double(await audio?.flush() ?? 0)
    // What the person heard of it is what the call said.
    var before = 0.0
    var text: [String] = []
    for line in lines {
      if before < heard || (heard == 0 && text.isEmpty) { text.append(line.text) }
      before += line.milliseconds
    }
    continuation?.yield(.assistantDone(itemID: "free-reply-\(item)", text: text.joined(separator: " ")))
    continuation?.yield(.assistantPlaybackFinished)
  }

  private func take(_ event: VoiceAudioEvent) async {
    switch event {
    case .playbackDrained:
      isPlaying = false
      if !isRendering, queue.isEmpty { finishSpeaking() }
    case .interrupted:
      if isSpeaking { await cutOff() }
      continuation?.yield(.audioInterrupted)
    case .resumed: continuation?.yield(.audioResumed)
    case .routeChanged: continuation?.yield(.routeChanged)
    case .mediaServicesReset: await finish(error: RealtimeClientError.dropped)
    }
  }

  private func finish(error: (any Error)?) async {
    guard !isFinished else { return }
    isFinished = true
    tasks.forEach { $0.cancel() }
    turnTask?.cancel()
    progressTask?.cancel()
    speakTask?.cancel()
    queue = []
    await hearing?.stop()
    hearing = nil
    await audio?.stop()
    audio = nil
    continuation?.finish(throwing: error)
    continuation = nil
  }
}
