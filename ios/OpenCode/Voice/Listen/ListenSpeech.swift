import AVFoundation
import CryptoKit
import Dependencies
import Foundation
import os
import Sharing
import Synchronization

/// Listen: turning a finished reply's text into sound. The synthesizer is a
/// replaceable seam (`SpeechClient`); the built-in engine is the system's
/// speech synthesizer rendered to PCM. RHOBEAR voices for Listen ride the
/// voice gateway's TTS route — NEEDS BACKEND, noted in the adoption doc.
nonisolated struct SpeechAudio: Equatable, Sendable {
  /// Mono float samples at `sampleRate`.
  var samples: [Float]
  var sampleRate: Double

  /// PCM16 WAV for playback and the disk cache.
  func wavData() -> Data {
    let rate = UInt32(max(8_000, sampleRate))
    let dataSize = samples.count * 2
    var data = Data(capacity: 44 + dataSize)
    func appendASCII(_ s: String) { data.append(contentsOf: s.utf8) }
    func appendU32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    func appendU16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    appendASCII("RIFF")
    appendU32(UInt32(36 + dataSize))
    appendASCII("WAVE")
    appendASCII("fmt ")
    appendU32(16)
    appendU16(1)
    appendU16(1)
    appendU32(rate)
    appendU32(rate * 2)
    appendU16(2)
    appendU16(16)
    appendASCII("data")
    appendU32(UInt32(dataSize))
    for sample in samples {
      var pcm = Int16(max(-1, min(1, sample)) * Float(Int16.max)).littleEndian
      withUnsafeBytes(of: &pcm) { data.append(contentsOf: $0) }
    }
    return data
  }
}

/// A text-to-speech engine. The system engine runs on-device; a gateway-backed
/// RHOBEAR engine conforms here when its TTS route exists.
nonisolated struct SpeechClient: Sendable {
  /// Synthesizes the whole text to PCM under the controller's operation ID.
  /// Throws `CancellationError` when that exact operation is stopped.
  var synthesize: @Sendable (_ id: UUID, _ text: String) async throws -> SpeechAudio
  /// Stops only the matching in-flight synthesis; delayed stops cannot cancel
  /// a newer Listen operation.
  var stop: @Sendable (_ id: UUID) async -> Void
}

nonisolated extension SpeechClient: DependencyKey {
  static let liveValue = Self(
    synthesize: { id, text in try await SystemSpeechSynthesizer.shared.synthesize(id: id, text: text) },
    stop: { id in await SystemSpeechSynthesizer.shared.stop(id: id) }
  )

  static let testValue = Self(
    synthesize: { _, _ in throw CancellationError() },
    stop: { _ in }
  )
}

nonisolated extension DependencyValues {
  var speech: SpeechClient {
    get { self[SpeechClient.self] }
    set { self[SpeechClient.self] = newValue }
  }
}

/// NSObject-only delegate adapter. Every callback carries the identity assigned
/// to that exact utterance; the actor, not this callback object, owns synthesis.
nonisolated final class SpeechSynthesizerDelegateAdapter: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
  private let identities = Mutex<[ObjectIdentifier: UUID]>([:])
  private let callback: @Sendable (UUID, Bool) -> Void

  init(callback: @escaping @Sendable (UUID, Bool) -> Void) {
    self.callback = callback
    super.init()
  }

  func register(_ utterance: AVSpeechUtterance, id: UUID) {
    identities.withLock { $0[ObjectIdentifier(utterance)] = id }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    finish(utterance, finished: true)
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    finish(utterance, finished: false)
  }

  private func finish(_ utterance: AVSpeechUtterance, finished: Bool) {
    guard let id = identities.withLock({ $0.removeValue(forKey: ObjectIdentifier(utterance)) }) else { return }
    callback(id, finished)
  }
}

/// The system speech synthesizer as a PCM source. One synthesis at a time;
/// a new one (or `stop`) cancels the last. Each operation owns its continuation
/// and sample buffer, so late callbacks cannot complete a newer utterance.
private actor SystemSpeechSynthesizer {
  fileprivate static let shared = SystemSpeechSynthesizer()

  private typealias Samples = OSAllocatedUnfairLock<(samples: [Float], rate: Double)>
  private var continuation: (id: UUID, value: CheckedContinuation<SpeechAudio, any Error>, collected: Samples)?
  private lazy var adapter = SpeechSynthesizerDelegateAdapter { [weak self] id, finished in
    Task { await self?.finish(id: id, cancelled: !finished) }
  }
  private lazy var synthesizer: AVSpeechSynthesizer = {
    let synthesizer = AVSpeechSynthesizer()
    synthesizer.delegate = adapter
    return synthesizer
  }()

  func synthesize(id: UUID, text: String) async throws -> SpeechAudio {
    // A task cancelled before it reached the synthesizer must not displace the
    // operation that replaced it.
    try Task.checkCancellation()
    stopSpeaking()
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw CancellationError() }
    let collected = Samples(initialState: ([], 22_050))
    let utterance = AVSpeechUtterance(string: trimmed)
    // Nil (none picked, or since removed from this device) is the system's own voice.
    @Shared(.listenVoice) var picked
    if !picked.isEmpty { utterance.voice = AVSpeechSynthesisVoice(identifier: picked) }
    adapter.register(utterance, id: id)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SpeechAudio, any Error>) in
        guard !Task.isCancelled else {
          continuation.resume(throwing: CancellationError())
          return
        }
        self.continuation = (id, continuation, collected)
        // This lock belongs only to this utterance, even if an old callback or
        // buffer arrives after a stop/restart.
        synthesizer.write(utterance) { buffer in
          guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0,
                let channel = pcm.floatChannelData?[0]
          else { return }
          collected.withLock {
            $0.rate = pcm.format.sampleRate
            $0.samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength)))
          }
        }
      }
    } onCancel: {
      Task { await self.stop(id: id) }
    }
  }

  func stop(id: UUID) {
    guard continuation?.id == id else { return }
    stopSpeaking()
  }

  private func stopSpeaking() {
    guard let current = continuation else { return }
    continuation = nil
    synthesizer.stopSpeaking(at: .immediate)
    current.value.resume(throwing: CancellationError())
  }

  private func finish(id: UUID, cancelled: Bool) {
    guard let current = continuation, current.id == id else { return }
    continuation = nil
    if cancelled {
      current.value.resume(throwing: CancellationError())
    } else {
      let audio = current.collected.withLock { SpeechAudio(samples: $0.samples, sampleRate: $0.rate) }
      current.value.resume(returning: audio)
    }
  }
}

/// On-disk cache for synthesized replies, keyed by message, content revision,
/// voice and rate so a changed reply or voice re-synthesizes while replaying
/// an unchanged one costs nothing.
nonisolated struct ListenCache: Sendable {
  let directory: URL

  static let defaultDirectory = URL.cachesDirectory
    .appending(component: "OpenCode", directoryHint: .isDirectory)
    .appending(component: "listen", directoryHint: .isDirectory)

  init(directory: URL = Self.defaultDirectory) {
    self.directory = directory
  }

  /// The cache key: the message and its exact text (its revision), the voice
  /// and the speech rate. Any change is a different clip.
  static func key(messageID: String, text: String, voice: String, rate: Float) -> String {
    var hasher = SHA256()
    for part in [messageID, text, voice, String(rate)] {
      hasher.update(data: Data(part.utf8))
      hasher.update(data: Data([0]))
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  func load(key: String) -> Data? {
    let url = fileURL(for: key)
    guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
    return data
  }

  func save(_ data: Data, key: String) {
    guard !data.isEmpty else { return }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try data.write(to: fileURL(for: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      AppLog.voice.error("Couldn’t write listen clip: \((error as NSError).code)")
    }
  }

  private func fileURL(for key: String) -> URL {
    directory.appending(component: "\(key).wav")
  }
}
