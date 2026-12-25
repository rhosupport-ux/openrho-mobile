import XCTest

@testable import LocalVoice

/// One sentence spoken from downloaded files. LOCAL_VOICE_DIR holds the files, LOCAL_VOICE_OUT takes the sound.
final class SpeaksTests: XCTestCase {
    func testSpeaksOneSentence() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try XCTUnwrap(environment["LOCAL_VOICE_DIR"]))
        XCTAssertEqual(LocalVoice.missing(in: folder), [])

        let started = Date()
        let voice = try LocalVoice(folder: folder)
        let loaded = Date()
        var first: Date?
        var pieces = 0
        let speech = voice.speak("This voice is speaking on your phone, with no network at all.") { _ in
            if first == nil { first = Date() }
            pieces += 1
            return true
        }
        let done = Date()
        func ms(_ from: Date, _ to: Date) -> Int { Int(to.timeIntervalSince(from) * 1000) }
        print(
            "LocalVoice: load \(ms(started, loaded)) ms, first sound \(ms(loaded, first ?? done)) ms, "
                + "all \(ms(loaded, done)) ms, \(speech.samples.count * 1000 / max(speech.sampleRate, 1)) ms of sound, "
                + "\(pieces) pieces, pace \(voice.pace ?? 0)")
        XCTAssertGreaterThan(pieces, 1, "sound as it is made")
        XCTAssertNotNil(voice.pace)
        XCTAssertGreaterThan(speech.samples.count, speech.sampleRate, "more than a second")
        XCTAssertGreaterThan(speech.samples.map(abs).max() ?? 0, 0.1, "not silence")
        if let out = environment["LOCAL_VOICE_OUT"] { try wav(speech).write(to: URL(fileURLWithPath: out)) }
    }

    private func wav(_ speech: Speech) -> Data {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let size = UInt32(speech.samples.count * 2)
        let rate = UInt32(speech.sampleRate)
        text("RIFF"); number(36 + size); text("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(rate); number(rate * 2); number(UInt16(2)); number(UInt16(16))
        text("data"); number(size)
        for sample in speech.samples { number(Int16(max(-1, min(1, sample)) * 32767)) }
        return data
    }
}
