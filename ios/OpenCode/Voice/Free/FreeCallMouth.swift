import AVFoundation
import Dependencies
import Foundation
import Synchronization

/// This device's own voices as call audio. It goes through the call's engine rather than straight to the speaker,
/// so the echo canceller knows it and the microphone hears the person over it.
nonisolated struct FreeCallMouth: Sendable {
  /// `text` as PCM16 mono 24 kHz, in `voice` (a system identifier; empty is the voice iOS picks). Empty: no sound.
  var render: @Sendable (_ text: String, _ voice: String) async -> Data
}

nonisolated extension FreeCallMouth: DependencyKey {
  static let liveValue = Self(render: { text, voice in
    let sound = await SpokenPiece().render(text, voice: voice)
    // A voice since removed from this device, or one that fails, gives way to the system's own.
    if sound.isEmpty, !voice.isEmpty { return await SpokenPiece().render(text, voice: "") }
    return sound
  })
  static let testValue = Self(render: { _, _ in Data() })
}

nonisolated extension DependencyValues {
  var freeCallMouth: FreeCallMouth {
    get { self[FreeCallMouth.self] }
    set { self[FreeCallMouth.self] = newValue }
  }
}

/// One sentence. The synthesizer hands its buffers over on its own queue and marks the end with an empty one.
nonisolated private final class SpokenPiece: @unchecked Sendable {
  private struct State {
    var pcm = Data()
    var converter: ShareAudioBufferConverter?
    var waiting: CheckedContinuation<Data, Never>?
    var isOver = false
  }

  private static let patience: Duration = .seconds(12)
  private let synthesizer = AVSpeechSynthesizer()
  private let state = Mutex(State())

  func render(_ text: String, voice identifier: String) async -> Data {
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = identifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: identifier)
    let watchdog = Task { [weak self] in
      try await Task.sleep(for: Self.patience)
      self?.finish()
    }
    defer { watchdog.cancel() }
    return await withCheckedContinuation { continuation in
      state.withLock { $0.waiting = continuation }
      synthesizer.write(utterance) { [self] buffer in take(buffer) }
    }
  }

  private func take(_ buffer: AVAudioBuffer) {
    guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return finish() }
    state.withLock { state in
      if state.converter == nil {
        state.converter = ShareAudioBufferConverter(from: buffer.format, targetFormat: PCM.transportFormat)
      }
      guard let converted = state.converter?.convert(buffer, ownsMemory: true),
            let samples = converted.int16ChannelData?[0] else { return }
      state.pcm.append(UnsafeBufferPointer(start: samples, count: Int(converted.frameLength)))
    }
  }

  private func finish() {
    let (waiting, pcm) = state.withLock { state -> (CheckedContinuation<Data, Never>?, Data) in
      guard !state.isOver else { return (nil, Data()) }
      state.isOver = true
      defer { state.waiting = nil }
      return (state.waiting, state.pcm)
    }
    waiting?.resume(returning: pcm)
  }
}
