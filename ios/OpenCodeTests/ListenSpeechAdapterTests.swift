// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import AVFoundation
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct ListenSpeechAdapterTests {
  @Test func callbacksRetainTheirOwnUtteranceIdentityWhenReordered() {
    let events = LockIsolated<[(UUID, Bool)]>([])
    let adapter = SpeechSynthesizerDelegateAdapter { id, finished in
      events.withValue { $0.append((id, finished)) }
    }
    let synthesizer = AVSpeechSynthesizer()
    let first = AVSpeechUtterance(string: "first")
    let second = AVSpeechUtterance(string: "second")
    let firstID = UUID()
    let secondID = UUID()
    adapter.register(first, id: firstID)
    adapter.register(second, id: secondID)

    adapter.speechSynthesizer(synthesizer, didCancel: first)
    adapter.speechSynthesizer(synthesizer, didFinish: second)
    adapter.speechSynthesizer(synthesizer, didFinish: first)

    #expect(events.value.map(\.0) == [firstID, secondID])
    #expect(events.value.map(\.1) == [false, true])
    #expect(firstID != secondID)
  }
}
