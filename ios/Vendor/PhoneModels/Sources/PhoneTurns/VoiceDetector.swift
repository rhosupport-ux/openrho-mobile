#if canImport(CoreML)
import CoreML
import Foundation

/// Silero's voice detector on the phone: takes the microphone's sound, says for every quarter of a second how likely it is a voice.
/// Model: silero-vad 6.2.1 (MIT, Silero Team), as a Core ML file by FluidInference (MIT). See NOTICE.md.
public final class VoiceDetector {
  public static let sampleRate = 16_000.0
  public static let secondsPerPiece = Double(piece) / sampleRate
  private static let piece = 4_096
  /// The model also wants the last sounds of the piece before.
  private static let before = 64

  private let model: MLModel
  private let sound: MLMultiArray
  private var hidden: MLMultiArray
  private var cell: MLMultiArray
  private var waiting: [Float] = []
  private var last = [Float](repeating: 0, count: before)

  public init() throws {
    guard let file = Bundle.module.url(forResource: "silero-vad", withExtension: "mlmodelc") else { throw CocoaError(.fileNoSuchFile) }
    let settings = MLModelConfiguration()
    // Small enough for the processor, and the graphics chip is the language model's.
    settings.computeUnits = .cpuOnly
    model = try MLModel(contentsOf: file, configuration: settings)
    sound = try MLMultiArray(shape: [1, NSNumber(value: Self.before + Self.piece)], dataType: .float32)
    hidden = try Self.empty()
    cell = try Self.empty()
  }

  private static func empty() throws -> MLMultiArray {
    let array = try MLMultiArray(shape: [1, 128], dataType: .float32)
    for i in 0..<array.count { array[i] = 0 }
    return array
  }

  /// - Parameter samples: mono, 16,000 a second, -1 to 1, in pieces of any length.
  /// - Returns: one number for each full quarter of a second.
  public func hear(_ samples: [Float]) throws -> [Double] {
    waiting += samples
    var found: [Double] = []
    while waiting.count >= Self.piece {
      let now = Array(waiting.prefix(Self.piece))
      waiting.removeFirst(Self.piece)
      for (i, sample) in (last + now).enumerated() { sound[i] = NSNumber(value: sample) }
      last = Array(now.suffix(Self.before))
      let given = try MLDictionaryFeatureProvider(dictionary: ["audio_input": sound, "hidden_state": hidden, "cell_state": cell])
      let result = try model.prediction(from: given)
      guard let voice = result.featureValue(for: "vad_output")?.multiArrayValue,
            let nextHidden = result.featureValue(for: "new_hidden_state")?.multiArrayValue,
            let nextCell = result.featureValue(for: "new_cell_state")?.multiArrayValue
      else { throw CocoaError(.coderReadCorrupt) }
      (hidden, cell) = (nextHidden, nextCell)
      found.append(voice[0].doubleValue)
    }
    return found
  }
}
#endif
