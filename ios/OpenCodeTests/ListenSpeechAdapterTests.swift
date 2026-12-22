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
    let firstID = adapter.register(first)
    let secondID = adapter.register(second)

    adapter.speechSynthesizer(synthesizer, didCancel: first)
    adapter.speechSynthesizer(synthesizer, didFinish: second)
    adapter.speechSynthesizer(synthesizer, didFinish: first)

    #expect(events.value.map(\.0) == [firstID, secondID])
    #expect(events.value.map(\.1) == [false, true])
    #expect(firstID != secondID)
  }
}
