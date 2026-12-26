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
    // Links stay as phones already out accept them: the picture is in the QR's JSON only.
    #expect(OpenCodePairingLink.decode("http://10.0.0.5:4096/auth/connect/ABCD1234")?.picture == nil)
  }

  @Test
  func aScannedCodeWithAPictureWaitsForTheYes() async {
    let seen = LockIsolated<[String]>([])
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.pairingSend = { request in seen.withValue { $0.append(request.url?.path() ?? "") } }
    }
    store.exhaustivity = .off
    await store.send(.pairingCodeScanned(payload))
    await store.finish()
    #expect(seen.value == ["/auth/connect/ABCD1234/seen"])
    #expect(store.state.pendingPairing?.link.picture == "lighthouse")
    #expect(store.state.connectionAttempt == nil)
  }

  @Test
  func aLinkSomebodySentKeepsTheAlertAndSendsNothing() async throws {
    let fragment = Data(payload.utf8).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    let url = try #require(URL(string: "https://opencode.ai/pair#\(fragment)"))
    let seen = LockIsolated<[URLRequest]>([])
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.pairingSend = { request in seen.withValue { $0.append(request) } }
    }
    store.exhaustivity = .off
    await store.send(.pairingURLOpened(url))
    await store.finish()
    #expect(store.state.pendingPairing != nil)
    #expect(store.state.pendingPairing?.link.picture == nil)
    #expect(seen.value.isEmpty)
  }

  @Test
  func anAccountComputerIsGreetedOnceWithTheSharedPicture() throws {
    #expect(PairingGreeting.index(machine: "machine-1", phone: "phone-1", count: 4) == 3)
    #expect(PairingGreeting.index(machine: "mch_8f3a", phone: "iphone-91c2", count: 4) == 0)
    let defaults = try #require(UserDefaults(suiteName: "pairing-greeting-test"))
    defaults.removePersistentDomain(forName: "pairing-greeting-test")
    defaults.set("phone-1", forKey: "pairing-device-id")
    let server = OpenCodeServer(url: "https://api.rhobear.ai/v1/machines/machine-1/c", username: "opencode", password: "")
    let greeting = try #require(PairingGreeting.take(for: server, in: defaults))
    #expect(greeting.picture.id == "lighthouse")
    #expect(greeting.request.url?.absoluteString == "https://api.rhobear.ai/v1/machines/machine-1/c/v1/health?picture=3")
    #expect(PairingGreeting.take(for: server, in: defaults) == nil)
  }
}
