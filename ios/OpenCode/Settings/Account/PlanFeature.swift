import ComposableArchitecture
import Foundation

/// The account's plan, whoever bills it, and the three plans to buy while it
/// has none. One plan per account: with one, nothing is offered, and the cloud
/// is asked again before the App Store's sheet opens. The same steps as
/// Android's `AppFeaturePlans.kt`.
@Reducer
struct PlanFeature {
  @ObservableState
  struct State: Equatable {
    /// What the section shows, as one answer.
    var shown = Shown()
    var isLoading = false
    /// The product whose purchase is under way.
    var buying: String?
    @Shared(.rhobearAccount) var account: RhobearAccount?
  }

  nonisolated struct Shown: Equatable, Sendable {
    /// Nil until the cloud answers.
    var current: RhobearPlan?
    /// What can be bought now. Empty with a plan, and while a paid purchase still waits to be handed in.
    var offers: [StoreOffer] = []
    var notice: String?
    var error: String?
  }

  enum Action: Equatable {
    case requested
    case buyTapped(StoreOffer)
    case restoreTapped
    /// On the way to Apple's own page. Nobody waits for it, and a failure is nobody's concern but ours.
    case reasonGiven([CancelReason])
    /// The account that asked; an answer for another one is dropped.
    case loaded(RhobearAccount, Shown)
  }

  @Dependency(\.rhobearAccount) var client
  @Dependency(\.storePlans) var store
  @Dependency(\.haptics) var haptics

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      guard store.isOn, let account = state.account else { return .none }
      let desk = PlanDesk(account: account, cloud: client, store: store)
      switch action {
      case .requested:
        guard !state.isLoading, state.buying == nil else { return .none }
        state.isLoading = true
        return .run { send in await send(.loaded(account, desk.look())) }

      case .restoreTapped:
        guard !state.isLoading, state.buying == nil else { return .none }
        haptics.play(.tap)
        state.isLoading = true
        return .run { send in await send(.loaded(account, desk.restore())) }

      case let .reasonGiven(why):
        guard !why.isEmpty else { return .none }
        return .run { _ in try? await client.giveReason(account, why) }

      case let .buyTapped(offer):
        guard !state.isLoading, state.buying == nil, state.shown.offers.contains(offer) else { return .none }
        haptics.play(.tap)
        state.buying = offer.id
        state.shown.notice = nil
        state.shown.error = nil
        return .run { send in await send(.loaded(account, desk.buy(offer))) }

      case let .loaded(asked, shown):
        guard asked == account else { return .none }
        state.isLoading = false
        state.buying = nil
        state.shown = shown
        return .none
      }
    }
  }
}

/// What the phone does at the counter: ask the cloud, ask the store, hand in what is paid.
private nonisolated struct PlanDesk: Sendable {
  var account: RhobearAccount
  var cloud: RhobearAccountClient
  var store: StorePlansClient

  /// The plan now; without one, a paid purchase the cloud hasn't heard of is handed in before anything is offered.
  func look() async -> PlanFeature.Shown {
    do throws(RhobearAccountError) {
      var plan = try await cloud.plan(account)
      if plan.active {
        // Without the counts the plan still shows.
        plan.usage = try? await cloud.planUsage(account)
        return .init(current: plan)
      }
      // Every one is handed in: an old purchase the cloud can't find must not hide a good one.
      var open: PlanFeature.Shown?
      var waiting: PlanFeature.Shown?
      for paid in await store.owned() {
        guard let answer = await handIn(paid) else { continue }
        if answer.current?.active == true { open = open ?? answer } else { waiting = waiting ?? answer }
      }
      if let answer = open ?? waiting { return answer }
      guard let offers = await store.offers() else { return .init(current: plan, error: "Couldn’t reach the App Store. Try again.") }
      return .init(current: plan, offers: offers)
    } catch {
      return .init(error: planProblem(error))
    }
  }

  func restore() async -> PlanFeature.Shown {
    await store.restore()
    var shown = await look()
    if shown.current?.active != true, shown.error == nil { shown.notice = "There’s no plan to restore on this Apple Account." }
    return shown
  }

  func buy(_ offer: StoreOffer) async -> PlanFeature.Shown {
    let token: UUID
    do throws(RhobearAccountError) {
      token = try await cloud.preparePlanPurchase(account)
    } catch {
      var shown = await look()
      if error.code == "pack_active" { shown.offers = [] }
      shown.error = error.code == "pack_active" ? hasPlanMessage : planProblem(error)
      return shown
    }
    switch await store.buy(offer.id, token) {
    case let .bought(transaction):
      if let answer = await handIn(transaction) { return answer }
      return await look()
    case .pending:
      return .init(current: RhobearPlan.none, notice: pendingMessage)
    case .cancelled:
      return await look()
    case .failed:
      var shown = await look()
      if !shown.offers.isEmpty { shown.error = "Couldn’t finish in the App Store. Try again." }
      return shown
    }
  }

  /// Gives a paid purchase to the cloud. Nil when it is over (refunded or ended), so there is nothing to hand in.
  private func handIn(_ transaction: String) async -> PlanFeature.Shown? {
    do throws(RhobearAccountError) {
      try await cloud.verifyPlanPurchase(account, transactionID: transaction)
    } catch {
      switch error.code {
      // "purchase_not_found" is not one of these: a payment of a moment ago can look like that, and must not be sold again.
      case "purchase_refunded", "purchase_not_active":
        await store.finish(transaction)
        return nil
      case "purchase_pending":
        return .init(current: RhobearPlan.none, notice: pendingMessage)
      // Another plan was there first (the cloud's own alert goes to us), and the plan shows.
      case "pack_active":
        return .init(current: try? await cloud.plan(account), notice: hasPlanMessage)
      case "purchase_other_account":
        return .init(
          current: RhobearPlan.none,
          error: "The plan on this Apple Account belongs to another RHOBEAR account. Sign in with that one to use it."
        )
      default:
        return .init(current: RhobearPlan.none, error: notOpenMessage)
      }
    }
    await store.finish(transaction)
    do throws(RhobearAccountError) {
      let plan = try await cloud.plan(account)
      return .init(current: plan, error: plan.active ? nil : notOpenMessage)
    } catch {
      return .init(error: planProblem(error))
    }
  }
}

private nonisolated let hasPlanMessage = "This account already has a plan."
private nonisolated let notOpenMessage = "You’ve paid, but we couldn’t open your plan yet. You won’t pay twice."
private nonisolated let pendingMessage = "The App Store is still waiting for this payment. Your plan opens when it arrives."

private nonisolated func planProblem(_ error: RhobearAccountError) -> String {
  if error.code == "network" { return "Couldn’t reach RHOBEAR. Check your connection and try again." }
  if error.isSignedOut { return "Your RHOBEAR sign-in ended. Sign in again to see your plan." }
  return "Couldn’t get the plan. Try again."
}
