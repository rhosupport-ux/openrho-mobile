import Foundation
import SherpaOnnx

/// One piece of speech: mono samples between -1 and 1.
public struct Speech: Sendable {
    public let samples: [Float]
    public let sampleRate: Int
}

public struct MissingVoiceFiles: Error, CustomStringConvertible {
    public let names: [String]
    public var description: String { "Voice files missing: \(names.joined(separator: ", "))" }
}

/// A voice that speaks on the phone itself, with no network: Kyutai Pocket TTS on sherpa-onnx, read from the files
/// the person downloaded into one folder. The same model and voice files the desktop app uses.
///
/// Loading takes seconds and speaking takes longer, so neither belongs on the main thread. Load it once and keep it
/// (`Kept`) while a reading or a talk is open.
public final class LocalVoice {
    /// How finely each moment of sound is worked out. The engine's own default is 5; with 2 the first sound came
    /// about three times sooner on an emulator and two transcribers still read the words back.
    public static let defaultSteps = 2

    /// The reference recording that gives the voice its sound.
    public static let voiceFile = "alba.wav"

    /// Every file the voice needs. Addresses, sizes and sums: shared/local-voice.json.
    public static let files = [
        "lm_flow.int8.onnx", "lm_main.int8.onnx", "encoder.onnx", "decoder.int8.onnx",
        "text_conditioner.onnx", "vocab.json", "token_scores.json", voiceFile,
    ]

    /// The files that are not there yet.
    public static func missing(in folder: URL) -> [String] {
        files.filter { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    private let engine: SherpaOnnxOfflineTtsWrapper
    private let reference: SherpaOnnxWaveWrapper
    private let steps: Int
    private let turn = NSLock()

    /// Seconds of sound for each second of making it, from the last `speak` on this phone. Under 1 the sound is made
    /// slower than it plays: make it ahead of a reading, and do not offer this voice for a talk.
    public private(set) var pace: Float?

    public init(folder: URL, threads: Int = 2, steps: Int = LocalVoice.defaultSteps) throws {
        self.steps = steps
        let missing = Self.missing(in: folder)
        guard missing.isEmpty else { throw MissingVoiceFiles(names: missing) }
        func path(_ name: String) -> String { folder.appendingPathComponent(name).path }
        let pocket = sherpaOnnxOfflineTtsPocketModelConfig(
            lmFlow: path("lm_flow.int8.onnx"),
            lmMain: path("lm_main.int8.onnx"),
            encoder: path("encoder.onnx"),
            decoder: path("decoder.int8.onnx"),
            textConditioner: path("text_conditioner.onnx"),
            vocabJson: path("vocab.json"),
            tokenScoresJson: path("token_scores.json")
        )
        var config = sherpaOnnxOfflineTtsConfig(model: sherpaOnnxOfflineTtsModelConfig(numThreads: threads, pocket: pocket))
        engine = SherpaOnnxOfflineTtsWrapper(config: &config)
        reference = SherpaOnnxWaveWrapper.readWave(filename: path(Self.voiceFile))
    }

    private final class Listener {
        let rate: Int
        let onPiece: (Speech) -> Bool
        var wanted = true
        /// The time the caller spent with the pieces, which is not the phone's pace.
        var waited: TimeInterval = 0
        init(rate: Int, onPiece: @escaping (Speech) -> Bool) {
            self.rate = rate
            self.onPiece = onPiece
        }
    }

    /// Speaks `text` piece by piece; `onPiece` gets the sound as it is made and returns false to stop. Returns all of
    /// the sound that was made.
    public func speak(_ text: String, onPiece: @escaping (Speech) -> Bool = { _ in true }) -> Speech {
        turn.lock()
        defer { turn.unlock() }
        var request = SherpaOnnxGenerationConfigSwift()
        request.referenceAudio = reference.samples
        request.referenceSampleRate = reference.sampleRate
        request.numSteps = steps
        let rate = Int(engine.sampleRate)
        let listener = Listener(rate: rate, onPiece: onPiece)
        let callback: TtsProgressCallbackWithArg = { samples, count, _, context in
            let listener = Unmanaged<Listener>.fromOpaque(context!).takeUnretainedValue()
            guard let samples, count > 0 else { return 1 }
            let piece = Speech(samples: Array(UnsafeBufferPointer(start: samples, count: Int(count))), sampleRate: listener.rate)
            let handed = Date()
            listener.wanted = listener.wanted && listener.onPiece(piece)
            listener.waited += Date().timeIntervalSince(handed)
            return listener.wanted ? 1 : 0
        }
        var made: [Float] = []
        let started = Date()
        withExtendedLifetime(listener) {
            for piece in pieces(text) {
                let audio = engine.generateWithConfig(
                    text: piece, config: request, callback: callback,
                    arg: Unmanaged.passUnretained(listener).toOpaque())
                made += audio.samples
                if !listener.wanted { break }
            }
        }
        let seconds = Date().timeIntervalSince(started) - listener.waited
        pace = paceOf(samples: made.count, rate: rate, seconds: seconds) ?? pace
        return Speech(samples: made, sampleRate: rate)
    }
}
