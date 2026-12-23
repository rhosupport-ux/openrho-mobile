#if canImport(CoreML)
import AVFoundation
import PhoneTurns
import Testing

struct VoiceDetectorTests {
  private func voice() throws -> [Float] {
    let url = try #require(Bundle.module.url(forResource: "voice", withExtension: "wav"))
    let file = try AVAudioFile(forReading: url)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    #expect(file.processingFormat.sampleRate == VoiceDetector.sampleRate)
    return Array(UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0], count: Int(buffer.frameLength)))
  }

  @Test func hearsAPersonAndThenTheSilence() throws {
    let detector = try VoiceDetector()
    var turns = TurnTaker()
    let quiet = [Float](repeating: 0, count: 32_000)
    var events: [TurnTaker.Event] = []
    let sound = try quiet + voice() + quiet
    // The microphone hands over pieces of its own length.
    for start in stride(from: 0, to: sound.count, by: 1_600) {
      for voice in try detector.hear(Array(sound[start..<min(start + 1_600, sound.count)])) {
        if let event = turns.hear(voice: voice, seconds: VoiceDetector.secondsPerPiece, whileAnswering: false) { events.append(event) }
      }
    }
    #expect(events.first == .started)
    #expect(events.last == .ended)
    #expect(!turns.personSpeaks)
  }

  @Test func noiseIsNotAPerson() throws {
    var random = SystemRandomNumberGenerator()
    let noise = (0..<48_000).map { _ in Float.random(in: -0.05...0.05, using: &random) }
    #expect(try VoiceDetector().hear(noise).allSatisfy { $0 < 0.5 })
  }
}
#endif
