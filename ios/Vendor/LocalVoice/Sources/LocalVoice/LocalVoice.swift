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
/// Loading takes a moment and speaking takes longer, so neither belongs on the main thread. One caller at a time.
public final class LocalVoice {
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

    public init(folder: URL, threads: Int = 2) throws {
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
        init(rate: Int, onPiece: @escaping (Speech) -> Bool) {
            self.rate = rate
            self.onPiece = onPiece
        }
    }

    /// Speaks `text`; `onPiece` gets the sound as it is made and returns false to stop.
    public func speak(_ text: String, onPiece: @escaping (Speech) -> Bool = { _ in true }) -> Speech {
        var request = SherpaOnnxGenerationConfigSwift()
        request.referenceAudio = reference.samples
        request.referenceSampleRate = reference.sampleRate
        let listener = Listener(rate: Int(engine.sampleRate), onPiece: onPiece)
        let callback: TtsProgressCallbackWithArg = { samples, count, _, context in
            let listener = Unmanaged<Listener>.fromOpaque(context!).takeUnretainedValue()
            guard let samples, count > 0 else { return 1 }
            let piece = Speech(samples: Array(UnsafeBufferPointer(start: samples, count: Int(count))), sampleRate: listener.rate)
            return listener.onPiece(piece) ? 1 : 0
        }
        return withExtendedLifetime(listener) {
            let audio = engine.generateWithConfig(
                text: text, config: request, callback: callback,
                arg: Unmanaged.passUnretained(listener).toOpaque())
            return Speech(samples: audio.samples, sampleRate: Int(audio.sampleRate))
        }
    }
}
