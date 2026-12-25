import Foundation
import LocalVoice
import PhoneLibrary
import Sharing
import Synchronization

/// The voice a person downloaded, reading answers on the phone itself (nothing leaves it).
/// Listen picks it by `id`, like one of iOS's own voices.
nonisolated enum PhoneVoice {
  static let id = "on-this-phone:alba"
  static let name = "Alba"

  /// What a reading needs to know of it; the sound comes from `live`.
  static let pick = VoiceMakerPick(maker: "this-phone", makerName: name, model: "alba", modelName: name)
  static let phone = OpenCodeServer(url: "", username: "", password: "")

  /// Reads with the files in the models folder.
  static let live = client { text in try await Engine.shared.say(text) }

  /// A reading's client that only speaks.
  static func client(_ say: @escaping @Sendable (String) async throws -> VoiceSpeechClip) -> ComputerSpeechClient {
    ComputerSpeechClient(
      makers: { _ in .noRoute }, models: { _, _ in .noRoute }, voices: { _, _, _ in .noAnswer },
      speak: { _, request in try await say(request.text) },
      transcribe: { _, _, _ in throw VoiceSpeechError.broken },
      play: { _ in }, stop: {}
    )
  }

  /// The files of the voice, when all of them are on the phone.
  static func folder(in library: PhoneLibrary = ThisPhone.library) async -> URL? {
    guard let card = PhoneModelCard.voices.first else { return nil }
    return await library.folder(card)
  }

  static func clip(_ samples: [Float], sampleRate: Int) -> VoiceSpeechClip {
    var pcm = Data(capacity: samples.count * 2)
    for sample in samples {
      withUnsafeBytes(of: Int16(max(-1, min(1, sample)) * Float(Int16.max)).littleEndian) { pcm.append(contentsOf: $0) }
    }
    return VoiceSpeechClip(audio: pcm, format: "pcm", sampleRate: sampleRate, channels: 1)
  }

  /// The loaded voice. Loading takes seconds and a fifth of a gigabyte: it stays for the next
  /// sentence, and goes when nobody listened for a while.
  nonisolated final class Engine: @unchecked Sendable {
    static let shared = Engine()
    /// Everything below is touched on this queue only; making sound is slow work.
    private let queue = DispatchQueue(label: "ai.openrho.phone-voice", qos: .userInitiated)
    private var voice: LocalVoice?
    private var uses = 0

    func say(_ text: String) async throws -> VoiceSpeechClip {
      guard let folder = await PhoneVoice.folder() else {
        // Deleted since it was picked: iOS's voice reads again.
        @Shared(.listenVoice) var picked
        $picked.withLock { if $0 == PhoneVoice.id { $0 = "" } }
        throw VoiceSpeechError.broken
      }
      let stop = Stop()
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { done in
          queue.async { [self] in
            done.resume(with: Result {
              if stop.isAsked { throw CancellationError() }
              let voice = try self.voice ?? LocalVoice(folder: folder)
              self.voice = voice
              let began = ContinuousClock.now
              let speech = voice.speak(text) { _ in !stop.isAsked }
              let sound = Double(speech.samples.count) / Double(max(1, speech.sampleRate))
              AppLog.voice.notice("The phone's voice made \(sound) s of sound in \((ContinuousClock.now - began).description)")
              letGoLater()
              if stop.isAsked { throw CancellationError() }
              guard !speech.samples.isEmpty else { throw VoiceSpeechError.broken }
              return PhoneVoice.clip(speech.samples, sampleRate: speech.sampleRate)
            })
          }
        }
      } onCancel: {
        stop.ask()
      }
    }

    private func letGoLater() {
      uses += 1
      let use = uses
      queue.asyncAfter(deadline: .now() + 60) { [self] in
        if uses == use { voice = nil }
      }
    }
  }
  /// Says to the thread that makes sound that nobody waits for it any more.
  private nonisolated final class Stop: Sendable {
    private let asked = Mutex(false)
    var isAsked: Bool { asked.withLock { $0 } }
    func ask() { asked.withLock { $0 = true } }
  }
}
