import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
@Suite(.serialized)
struct VoicePicturesTests {
  let server = OpenCodeServer(url: "http://pictures.example:4096", username: "", password: "")
  let session = OpenCodeSession(id: "ses_1", title: "Fix", projectID: "p", directory: "/project", updatedAt: .distantPast)

  /// A picture in the message box goes with the next thing said, and leaves the box only when it was taken.
  @Test func aPictureInTheMessageBoxGoesWithTheNextSpokenRequest() async {
    let picture = OpenCodeOutgoingAttachment(data: Data([1]), mime: "image/png")
    let note = OpenCodeOutgoingAttachment(data: Data([2]), mime: "text/plain", name: "note.txt")
    let carried = LockIsolated<[[UUID]]>([])
    var state = SessionFeature.State(server: server, session: session, cachedItems: [])
    var voice = VoiceFeature.State(server: server, session: session)
    voice.phase = .live
    voice.activeRoute = .phoneKey(.realtime)
    voice.usesDelegator = false
    state.voice = voice
    let store = TestStore(initialState: state) { SessionFeature() } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.openCodeClient.answerOpeningReads()
      $0.openCodeClient.modelCatalog = { _, _ in .init(models: []) }
      $0.voiceWork.submit = { target, _ throws(OpenCodeClientError) in
        carried.withValue { $0.append(target.pictures.map(\.id)) }
        if carried.value.count == 1 { throw OpenCodeClientError(message: "Offline") }
        return VoiceWorkAdmission(promptID: "msg_1")
      }
      $0.voiceWork.awaitReply = { _, _, _ in "A cat." }
      $0.voiceCall.completeFunction = { _, _ in }
      $0.voiceCall.updateInstructions = { _, _ in }
      $0.openCodeClient.getSession = { [session] _, _ in session }
      $0.openCodeClient.message = { _, _, _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "Offline") }
      $0.openCodeClient.transcript = { _, _, _ in [] }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.composerAttachments(.attachmentAdded(note)))
    await store.send(.composerAttachments(.attachmentAdded(picture)))
    await store.receive(\.voice.presented.picturesChanged)
    #expect(store.state.voice?.instructionsContext.pictures == 1)

    await store.send(.voice(.presented(.callEvent(.functionCall(callID: "c1", name: "delegate", arguments: .object(["text": .string("Describe the animal")]))))))
    await store.receive(\.voice.presented.workFailed)
    #expect(store.state.pendingAttachments.map(\.id) == [note.id, picture.id], "Refused, it waits for the next request")

    await store.send(.voice(.presented(.callEvent(.functionCall(callID: "c2", name: "delegate", arguments: .object(["text": .string("Describe the animal again")]))))))
    await store.receive(\.voice.presented.delegate.picturesSent)
    #expect(store.state.pendingAttachments.map(\.id) == [note.id])
    #expect(carried.value == [[picture.id], [picture.id]])
    await store.skipReceivedActions(strict: false)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func theVoiceModelHearsThatItCannotSeeThem() {
    #expect(VoiceInstructions.pictures(1).contains("You can't see it, the session can: it goes along"))
    #expect(VoiceInstructions.pictures(3).contains("3 pictures"))
  }
}
