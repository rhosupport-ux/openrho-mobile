import ComposableArchitecture
import Foundation
import Synchronization
import Testing
@testable import OpenCode

/// The plan on the account and buying one (`PlanFeature`), against a fake cloud and a fake App Store.
@MainActor
struct StorePlansTests {
  private let account = RhobearAccount(token: "session", email: "ada@example.com", signedInWith: "apple")
  private let token = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
  private let offers = [
    StoreOffer(id: "ai.rhobear.openrho.lite", price: "$12.99", detail: ""),
    StoreOffer(id: "ai.rhobear.openrho.pro", price: "$31.99", detail: ""),
    StoreOffer(id: "ai.rhobear.openrho.max", price: "$74.99", detail: ""),
  ]
  private nonisolated static let none = #"{"active":false,"credits":null}"#
  private nonisolated static func pro(_ channel: String) -> String {
    #"{"active":true,"plan":"tokens_pro","label":"Pro","channel":"\#(channel)","credits":{"granted":9000,"spent":1500,"left":7500,"periodEnd":"2027-01-22T10:00:00.000Z","renews":true}}"#
  }

  /// The cloud and the store as one test sees them.
  private nonisolated final class World: Sendable {
    let status = Mutex(StorePlansTests.none)
    let prepare: (Int, String)
    let verify: (Int, String)
    /// A purchase the cloud can't find, beside ones it knows.
    let unknown: String?
    /// Whether a purchase handed in shows as a plan at once.
    let opens: Bool
    let sent = Mutex<[String]>([])
    let bought = Mutex<[String]>([])
    let finished = Mutex<[String]>([])
    let reasons = Mutex<[String]>([])

    init(
      prepare: (Int, String) = (200, #"{"accountToken":"6f9619ff-8b86-d011-b42d-00c04fc964ff","products":{}}"#),
      verify: (Int, String) = (200, #"{"active":true}"#), unknown: String? = nil, opens: Bool = true
    ) {
      self.prepare = prepare
      self.verify = verify
      self.unknown = unknown
      self.opens = opens
    }

    var cloud: RhobearAccountClient {
      RhobearAccountClient { request in
        let path = request.url!.path()
        let answer: (Int, String)
        switch path {
        case "/v1/plans/status": answer = (200, self.status.withLock { $0 })
        case "/v1/plans/store/prepare": answer = self.prepare
        case "/v1/plans/store/verify":
          let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
          self.sent.withLock { $0.append(body) }
          if let unknown = self.unknown, body.contains(#""\#(unknown)""#) {
            answer = (404, #"{"error":"purchase_not_found"}"#)
            break
          }
          if self.verify.0 == 200, self.opens { self.status.withLock { $0 = StorePlansTests.pro("apple") } }
          answer = self.verify
        case "/v1/billing/plan/tokens/why":
          self.reasons.withLock { $0.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self)) }
          answer = (404, #"{"error":"no_plan"}"#)
        default: throw URLError(.notConnectedToInternet)
        }
        return (Data(answer.1.utf8), HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!)
      }
    }
  }

  private func store(
    _ world: World, isOn: Bool = true, sells: Bool = true, owned: [String] = [], answer: StoreAnswer = .bought("t1"), shown: PlanFeature.Shown = .init()
  ) -> TestStoreOf<PlanFeature> {
    var state = PlanFeature.State()
    state.shown = shown
    state.$account.withLock { $0 = account }
    let offers = offers
    let store = TestStore(initialState: state) { PlanFeature() } withDependencies: {
      $0.rhobearAccount = world.cloud
      $0.storePlans = StorePlansClient(
        isOn: isOn, offers: { sells ? offers : nil }, owned: { owned },
        buy: { product, token in
          world.bought.withLock { $0.append("\(product) \(token.uuidString)") }
          return answer
        },
        finish: { id in world.finished.withLock { $0.append(id) } }, restore: {}
      )
    }
    store.exhaustivity = .off
    return store
  }

  private var onSale: PlanFeature.Shown { .init(current: RhobearPlan.none, offers: offers) }

  @Test
  func switchedOffNothingIsAsked() async {
    let store = store(World(), isOn: false)
    await store.send(.requested)
    #expect(!store.state.isLoading)
    #expect(store.state.shown == .init())
  }

  @Test
  func withoutAPlanTheThreePlansShowTheStoresOwnPrices() async {
    let store = store(World())
    await store.send(.requested)
    await store.receive(\.loaded)
    #expect(store.state.shown == onSale)
    #expect(store.state.shown.offers.map(\.name) == ["Lite", "Pro", "Max"])
  }

  @Test
  func aStoreThatDoesNotAnswerSaysSo() async {
    let store = store(World(), sells: false)
    await store.send(.requested)
    await store.receive(\.loaded)
    #expect(store.state.shown.error == "Couldn’t reach the App Store. Try again.")
  }

  @Test
  func aPlanBoughtElsewhereIsShownAndNothingIsForSale() async {
    let world = World()
    world.status.withLock { $0 = Self.pro("web") }
    let store = store(world)
    await store.send(.requested)
    await store.receive(\.loaded)
    #expect(store.state.shown.current?.label == "Pro")
    #expect(store.state.shown.current?.credits?.left == 7500)
    #expect(store.state.shown.offers.isEmpty)
  }

  @Test
  func buyingAsksTheCloudFirstThenTheStoreThenOpensThePlan() async {
    let world = World()
    let store = store(world, shown: onSale)
    await store.send(.buyTapped(offers[1])) { $0.buying = "ai.rhobear.openrho.pro" }
    await store.receive(\.loaded)
    #expect(world.bought.withLock { $0 } == ["ai.rhobear.openrho.pro \(token.uuidString)"])
    #expect(world.sent.withLock { $0 }.count == 1)
    #expect(world.sent.withLock { $0 }.first?.contains(#""transactionId":"t1""#) == true)
    #expect(world.finished.withLock { $0 } == ["t1"])
    #expect(store.state.shown.current?.channel == "apple")
    #expect(store.state.shown.offers.isEmpty)
    #expect(store.state.buying == nil)
  }

  @Test
  func aPlanBoughtMeanwhileStopsThePurchaseBeforeTheStoresSheet() async {
    let world = World(prepare: (409, #"{"error":"pack_active"}"#))
    let store = store(world, shown: onSale)
    await store.send(.buyTapped(offers[0]))
    await store.receive(\.loaded)
    #expect(world.bought.withLock { $0 }.isEmpty)
    #expect(store.state.shown.error == "This account already has a plan.")
    #expect(store.state.shown.offers.isEmpty, "Nothing is for sale beside that sentence")
  }

  @Test
  func anOldPurchaseTheCloudCannotFindDoesNotHideAGoodOne() async {
    let world = World(unknown: "t-old")
    let store = store(world, owned: ["t-old", "t-new"])
    await store.send(.requested)
    await store.receive(\.loaded)
    #expect(world.sent.withLock { $0 }.count == 2)
    #expect(world.finished.withLock { $0 } == ["t-new"])
    #expect(store.state.shown.current?.channel == "apple")
    #expect(store.state.shown.error == nil)
  }

  @Test
  func aPaidPlanTheCloudDoesNotShowYetDoesNotVanish() async {
    let store = store(World(opens: false), shown: onSale)
    await store.send(.buyTapped(offers[1]))
    await store.receive(\.loaded)
    #expect(store.state.shown.error == "You’ve paid, but we couldn’t open your plan yet. You won’t pay twice.")
    #expect(store.state.shown.offers.isEmpty)
  }

  @Test
  func closingTheSheetIsNotAnErrorAndAWaitingPaymentSaysSo() async {
    let world = World()
    let closed = store(world, answer: .cancelled, shown: onSale)
    await closed.send(.buyTapped(offers[0]))
    await closed.receive(\.loaded)
    #expect(closed.state.shown == onSale)
    let waiting = store(world, answer: .pending, shown: onSale)
    await waiting.send(.buyTapped(offers[0]))
    await waiting.receive(\.loaded)
    #expect(waiting.state.shown.notice == "The App Store is still waiting for this payment. Your plan opens when it arrives.")
    #expect(waiting.state.shown.offers.isEmpty)
    #expect(world.sent.withLock { $0 }.isEmpty)
  }

  @Test
  func aPaidPlanTheCloudHasNotHeardOfIsHandedInWhenTheSheetOpens() async {
    let world = World()
    let store = store(world, owned: ["t9"])
    await store.send(.requested)
    await store.receive(\.loaded)
    #expect(world.finished.withLock { $0 } == ["t9"])
    #expect(store.state.shown.current?.channel == "apple")
  }

  @Test
  func paidButNotOpenedIsNeverOfferedAgainNorForgotten() async {
    for (refusal, message) in [
      ((404, #"{"error":"purchase_not_found"}"#), "You’ve paid, but we couldn’t open your plan yet. You won’t pay twice."),
      ((503, #"{"error":"store_unavailable"}"#), "You’ve paid, but we couldn’t open your plan yet. You won’t pay twice."),
      ((409, #"{"error":"purchase_other_account"}"#), "The plan on this Apple Account belongs to another RHOBEAR account. Sign in with that one to use it."),
    ] {
      let world = World(verify: refusal)
      let store = store(world, owned: ["t9"])
      await store.send(.requested)
      await store.receive(\.loaded)
      #expect(store.state.shown.error == message)
      #expect(store.state.shown.offers.isEmpty)
      #expect(world.finished.withLock { $0 }.isEmpty)
    }
  }

  @Test
  func aRefundedPurchaseLeavesThePlansForSale() async {
    let world = World(verify: (409, #"{"error":"purchase_refunded"}"#))
    let store = store(world, owned: ["t8", "t9"])
    await store.send(.requested)
    await store.receive(\.loaded)
    #expect(store.state.shown == onSale)
    #expect(world.finished.withLock { $0 } == ["t8", "t9"])
  }

  @Test
  func aReasonIsHandedOnAndARefusalOfItIsNotTheirs() async {
    let world = World()
    let store = store(world, shown: onSale)
    await store.send(.reasonGiven([]))
    await store.send(.reasonGiven([.costs, .once]))
    await store.finish()
    #expect(world.reasons.withLock { $0 } == [#"{"why":["costs","once"]}"#])
    #expect(store.state.shown == onSale)
  }

  @Test
  func youSaysWhenAPlanRenewsAndOnlyAfterTheStoreThatItEnds() throws {
    func plan(_ channel: String, renews: Bool = true) -> RhobearPlan {
      RhobearPlan(active: true, label: "Pro", channel: channel, credits: .init(granted: 1, left: 1, periodEnd: "2027-01-14T12:00:00.000Z", renews: renews))
    }
    let day = try #require(plan("apple").day)
    #expect(plan("apple").note == "Apple holds this plan, so you cancel it on Apple’s own page.")
    #expect(plan("web").note == nil)
    #expect(plan("apple", renews: false).note == "Your plan ends on \(day). You keep everything until then.")
    #expect(plan("apple").whatStays == "Your plan runs until \(day). You keep everything until then. After that the credits from this plan end. Credit you bought yourself stays yours.")
  }

  @Test
  func whatWasDoneIsSaidInTheCloudsOwnCounts() throws {
    let answer = #"{"line":"tokens","label":"Pro","since":"2026-12-14T12:00:00.000Z","used":[{"icon":"imagine","n":12,"what":"pictures"},{"icon":"builds","n":1,"what":"answer from a model"}],"after":""}"#
    let usage = try JSONDecoder().decode(RhobearPlan.Usage.self, from: Data(answer.utf8))
    #expect(usage.lines == ["12 pictures", "1 answer from a model"])
    #expect(usage.day != nil)
    #expect(RhobearPlan.Usage(used: []).lines.isEmpty)
  }
}
