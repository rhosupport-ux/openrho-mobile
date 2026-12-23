import AVFoundation
import Dependencies
import Foundation
import Speech

/// The call's hearing: microphone audio in, words out, on this device wherever it can.
nonisolated struct FreeCallEars: Sendable {
  struct Heard: Equatable, Sendable {
    /// The words of this stretch. One that isn't final is replaced by the next.
    var text: String
    var isFinal: Bool
  }

  struct Hearing: Sendable {
    var heard: AsyncThrowingStream<Heard, any Error>
    /// PCM16 mono 24 kHz, as the call captures it.
    var hear: @Sendable (Data) async -> Void
    /// Makes the words so far final.
    var settle: @Sendable () async -> Void
    var stop: @Sendable () async -> Void
  }

  var open: @Sendable () async throws -> Hearing
  /// Whether speech never leaves this device while it is turned into words.
  var staysHere: @Sendable () async -> Bool

  static func speechStaysHere() async -> Bool {
    @Dependency(\.freeCallEars) var ears
    return await ears.staysHere()
  }
}

nonisolated extension FreeCallEars: DependencyKey {
  static let liveValue = Self(
    open: {
      if await SpeechSetup.hearsThisLanguage(), let model = await loadSoon() {
        return try await hearing(with: model)
      }
      guard let ears = RecognizerEars() else { throw DictationError.localeUnsupported }
      return try await ears.open()
    },
    staysHere: {
      if await SpeechSetup.hearsThisLanguage() { return true }
      return SFSpeechRecognizer()?.supportsOnDeviceRecognition ?? false
    }
  )

  static let testValue = Self(
    open: { Hearing(heard: .finished(), hear: { _ in }, settle: {}, stop: {}) },
    staysHere: { true }
  )

  /// The better model, unless it is still being downloaded: then this call uses the one iOS brings.
  private static func loadSoon() async -> LoadedSpeech? {
    let load = Task { try? await SpeechSetup.loaded() }
    return await withTaskGroup(of: LoadedSpeech?.self) { group in
      group.addTask { await load.value }
      group.addTask {
        try? await Task.sleep(for: .seconds(5))
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }

  private static func hearing(with loaded: LoadedSpeech) async throws -> Hearing {
    let (input, builder) = AsyncStream<AnalyzerInput>.makeStream()
    let converter = BufferConverter(from: PCM.playbackFormat, to: loaded.format)
    try await loaded.analyzer.start(inputSequence: input)
    let heard = AsyncThrowingStream<Heard, any Error> { continuation in
      let task = Task {
        do {
          for try await result in loaded.transcriber.results {
            continuation.yield(Heard(text: String(result.text.characters), isFinal: result.isFinal))
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
    return Hearing(
      heard: heard,
      hear: { chunk in
        guard let buffer = PCM.playbackBuffer(from: chunk), let converted = converter.convert(buffer) else { return }
        builder.yield(AnalyzerInput(buffer: converted))
      },
      settle: { try? await loaded.analyzer.finalize(through: nil) },
      stop: {
        builder.finish()
        await loaded.analyzer.cancelAndFinishNow()
      }
    )
  }
}

nonisolated extension DependencyValues {
  var freeCallEars: FreeCallEars {
    get { self[FreeCallEars.self] }
    set { self[FreeCallEars.self] = newValue }
  }
}

/// iOS's earlier speech recognition, for a language or a device the newer model doesn't serve.
/// One request hears one turn; the next begins as it ends.
private actor RecognizerEars {
  private struct Result: Sendable {
    var request: Int
    var text: String?
    var isFinal: Bool
    var failed: Bool
  }

  private let recognizer: SFSpeechRecognizer
  private let results: AsyncStream<Result>
  private let report: AsyncStream<Result>.Continuation
  private let heard: AsyncThrowingStream<FreeCallEars.Heard, any Error>
  private let continuation: AsyncThrowingStream<FreeCallEars.Heard, any Error>.Continuation
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var number = 0
  /// Requests in a row that failed before they heard a word: silence does that, and so does a recognizer that can't.
  private var failures = 0
  private var began = ContinuousClock.now
  private var reader: Task<Void, Never>?
  private var isOver = false

  init?() {
    guard let recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else { return nil }
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    recognizer.queue = queue
    self.recognizer = recognizer
    (results, report) = AsyncStream<Result>.makeStream()
    (heard, continuation) = AsyncThrowingStream<FreeCallEars.Heard, any Error>.makeStream()
  }

  func open() async throws -> FreeCallEars.Hearing {
    guard await Self.isAllowed() else { throw FreeCallError.speechDenied }
    guard recognizer.isAvailable else { throw FreeCallError.cannotHear }
    let results = results
    reader = Task { [weak self] in
      for await result in results { await self?.take(result) }
    }
    begin()
    return FreeCallEars.Hearing(
      heard: heard,
      hear: { [self] in await hear($0) },
      settle: { [self] in await settle() },
      stop: { [self] in await stop() }
    )
  }

  private nonisolated static func isAllowed() async -> Bool {
    if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
    return await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
    }
  }

  private func begin() {
    guard !isOver else { return }
    number += 1
    began = .now
    let number = number
    let report = report
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
    request.addsPunctuation = true
    request.taskHint = .dictation
    self.request = request
    task = recognizer.recognitionTask(with: request) { @Sendable result, error in
      report.yield(Result(
        request: number, text: result?.bestTranscription.formattedString,
        isFinal: result?.isFinal ?? false, failed: error != nil
      ))
    }
  }

  private func hear(_ chunk: Data) {
    guard let buffer = PCM.playbackBuffer(from: chunk) else { return }
    request?.append(buffer)
  }

  private func settle() {
    request?.endAudio()
    begin()
  }

  private func take(_ result: Result) async {
    guard !isOver else { return }
    if let text = result.text, !text.isEmpty {
      failures = 0
      continuation.yield(FreeCallEars.Heard(text: text, isFinal: result.isFinal))
    }
    guard result.request == number, result.isFinal || result.failed else { return }
    if result.failed {
      failures = began.duration(to: .now) < .seconds(1) ? failures + 1 : 0
      guard failures < 5 else {
        continuation.finish(throwing: FreeCallError.cannotHear)
        return
      }
    }
    begin()
  }

  private func stop() {
    isOver = true
    reader?.cancel()
    report.finish()
    task?.cancel()
    request = nil
    continuation.finish()
  }
}

nonisolated enum FreeCallError: Error, LocalizedError, Equatable {
  case speechDenied
  case cannotHear

  var errorDescription: String? {
    switch self {
    case .speechDenied: "Speech recognition is off for OpenRho. Turn it on in the Settings app, then tap the wave again."
    case .cannotHear: "This device can’t turn speech into words right now. Try again in a moment."
    }
  }
}
