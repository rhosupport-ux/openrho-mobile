import ComposableArchitecture
import Testing
@testable import OpenCode

@MainActor
struct PairingPictureTests {
  private let payload = #"{"code":"ABCD1234","urls":["http://10.0.0.5:4096"],"picture":"lighthouse"}"#

  @Test
  func thePicturesAreWholeAndTheQRNamesOne() throws {
    #expect(PairingPicture.all.map(\.id) == ["windmill", "castle", "frog", "lighthouse"])
    #expect(PairingPicture.all.allSatisfy { $0.dots.count == PairingPicture.side * PairingPicture.side * 3 && !$0.points.isEmpty })
    let link = try #require(OpenCodePairingLink.decode(payload))
    #expect(link.picture == "lighthouse")
    #expect(link.normalizedForRedemption.picture == "lighthouse")
    #expect(OpenCodePairingLink.decode("http://10.0.0.5:4096/auth/connect/ABCD1234?picture=frog")?.picture == "frog")
  }

  @Test
  func aScannedCodeWithAPictureWaitsForTheYes() async {
    let seen = LockIsolated<[String]>([])
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.pairingSeen = { link in seen.withValue { $0.append(link.code) } }
    }
    store.exhaustivity = .off
    await store.send(.pairingCodeScanned(payload))
    await store.finish()
    #expect(seen.value == ["ABCD1234"])
    #expect(store.state.pendingPairing?.link.picture == "lighthouse")
    #expect(store.state.connectionAttempt == nil)
  }
}
