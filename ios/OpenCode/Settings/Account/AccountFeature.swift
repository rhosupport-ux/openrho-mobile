import ComposableArchitecture
import Foundation

/// Signing in to RHOBEAR and "Your servers": the account's computers from
/// `GET /v1/machines`, each reached through the cloud's relay with the session
/// instead of a password. Pairing and an address stay the other ways in.
/// `AppFeature+Account.swift` connects to the computer picked and forgets the
/// servers a sign-out leaves behind.
@Reducer
struct AccountFeature {
  @ObservableState
  struct State: Equatable {
    /// The account sheet, over the onboarding, Servers or Settings.
    var isPresented = false
    /// The sign-in waiting to come back on `openrho://auth/done`; only this phone holds its secret.
    /// Kept in the keychain: iOS may close the app while the person is in Mail, looking for the link.
    @Shared(.rhobearPendingSignIn) var pending: PendingSignIn?
    /// The ways in the cloud offers; nil until it answers, empty while switched off.
    var methods: [String]?
    var isLoadingMethods = false
    /// A start or finish call is out, or the sign-in page is open.
    var isWorking = false
    /// The address an emailed sign-in link went to.
    var emailSentTo: String?
    /// Nil until the first list arrives.
    var machines: [RhobearMachine]?
    var isLoadingMachines = false
    /// What is left of the account's credit; nil until the cloud has said.
    var credit: Credit?
    var isDeleting = false
    /// Asked the cloud to end the session; until it says so the phone is signed in.
    var isSigningOut = false
    /// How a deletion went, when that isn't an error.
    var notice: String?
    var error: String?
    /// The account's plan, and buying one (`PlanFeature.swift`).
    var plan = PlanFeature.State()
    @Shared(.rhobearAccount) var account: RhobearAccount?
  }

  nonisolated enum Credit: Equatable, Sendable {
    /// US dollars.
    case left(Double)
    case unread

    var text: String {
      switch self {
      // Rounded down: never more than there is.
      case let .left(dollars):
        "RHOBEAR credit: \(dollars.formatted(.currency(code: "USD").precision(.fractionLength(2)).rounded(rule: .down))) left"
      case .unread: "Couldn’t read your RHOBEAR credit just now."
      }
    }
  }

  nonisolated struct PendingSignIn: Equatable, Codable, Sendable, CustomStringConvertible {
    var handoff: String
    var secret: String

    /// The secret proves this phone started the sign-in: never in a log.
    var description: String { "PendingSignIn" }
  }

  enum Action: Equatable {
    /// Opens the sheet ("Sign in with RHOBEAR", "Your Servers").
    case opened
    case dismissed
    /// Asks again for what the sheet shows: the ways in, or the computers.
    case refreshed
    /// While Connect your computer shows: asks every few seconds, so a computer signed in shows up by itself.
    case computersWatched
    case optionsLoaded(Result<[String], RhobearAccountError>)
    /// `method` is apple, google, github or email (then `email` gets the link).
    case signInTapped(method: String, email: String?)
    case signInStarted(email: String?, Result<RhobearAccountClient.Started, RhobearAccountError>)
    case browserClosed(handoff: String, WebSignInClient.Outcome)
    /// `openrho://auth/done?…` opened the app: the emailed link.
    case linkOpened(URL)
    case signInFinished(handoff: String, Result<RhobearAccount, RhobearAccountError>)
    case machinesLoaded(RhobearAccount, Result<[RhobearMachine], RhobearAccountError>)
    /// You opened: what is left of the credit is asked anew, never remembered.
    case creditRequested
    case creditLoaded(RhobearAccount, Result<Double, RhobearAccountError>)
    case machineTapped(RhobearMachine)
    case signOutTapped
    /// Nil: the cloud ended the session.
    case signOutAnswered(RhobearAccount, RhobearAccountError?)
    /// The person confirmed deleting the account and wants no copy of their data.
    case deleteConfirmed
    case deleted(RhobearAccount, Result<Bool, RhobearAccountError>)
    case plan(PlanFeature.Action)
    case delegate(Delegate)
  }

  @CasePathable
  enum Delegate: Equatable {
    /// Connect to one of the account's computers.
    case connect(OpenCodeServer)
    /// The session is gone from this phone: so are the servers it signed in.
    case signedOut
  }

  nonisolated enum CancelID { case signIn, machines, credit }

  @Dependency(\.phoneConnectors) var connectors
  @Dependency(\.rhobearAccount) var client
  @Dependency(\.webSignIn) var webSignIn
  @Dependency(\.haptics) var haptics
  @Dependency(\.continuousClock) var clock
  @Dependency(\.storePlans) var storePlans

  var body: some Reducer<State, Action> {
    Scope(state: \.plan, action: \.plan) { PlanFeature() }
    Reduce(core)
  }

  /// A method and not a closure: Swift then checks it statement by statement and names a mistake where it is.
  private func core(into state: inout State, action: Action) -> Effect<Action> {
    switch action {
    case .opened:
      state.isPresented = true
      state.error = nil
      state.notice = nil
      return refresh(&state)

    case .dismissed:
      state.isPresented = false
      return .none

    case .refreshed:
      state.error = nil
      return refresh(&state)

    case .computersWatched:
      let clock = clock
      return .run { send in
        while !Task.isCancelled {
          await send(.refreshed)
          try await clock.sleep(for: .seconds(5))
        }
      }

    case let .optionsLoaded(result):
      state.isLoadingMethods = false
      switch result {
      case let .success(methods): state.methods = methods
      case let .failure(error): state.error = accountProblem(error)
      }
      return .none

    case let .signInTapped(method, email):
      guard !state.isWorking else { return .none }
      haptics.play(.tap)
      state.isWorking = true
      state.error = nil
      state.notice = nil
      state.emailSentTo = nil
      state.$pending.withLock { $0 = nil }
      let client = client
      return .run { send in
        do throws(RhobearAccountError) {
          await send(.signInStarted(email: email, .success(try await client.start(method, email: email))))
        } catch {
          await send(.signInStarted(email: email, .failure(error)))
        }
      }
      .cancellable(id: CancelID.signIn, cancelInFlight: true)

    case let .signInStarted(_, .failure(error)):
      state.isWorking = false
      state.error = accountProblem(error)
      return .none

    case let .signInStarted(email, .success(started)):
      state.$pending.withLock { $0 = PendingSignIn(handoff: started.handoff, secret: started.secret) }
      guard let url = started.url else {
        state.isWorking = false
        state.emailSentTo = email
        return .none
      }
      let webSignIn = webSignIn
      return .run { send in
        await send(.browserClosed(handoff: started.handoff, await webSignIn.open(url)))
      }
      .cancellable(id: CancelID.signIn, cancelInFlight: true)

    case let .browserClosed(handoff, outcome):
      guard state.pending?.handoff == handoff else { return .none }
      switch outcome {
      case let .returned(url):
        return returned(url, &state)
      case .cancelled:
        state.$pending.withLock { $0 = nil }
        state.isWorking = false
        return .none
      case .failed:
        state.$pending.withLock { $0 = nil }
        state.isWorking = false
        state.error = "Couldn’t open the sign-in page. Try again."
        return .none
      }

    case let .linkOpened(url):
      return returned(url, &state)

    case let .signInFinished(handoff, result):
      guard state.pending?.handoff == handoff else { return .none }
      state.$pending.withLock { $0 = nil }
      state.isWorking = false
      switch result {
      case let .failure(error):
        state.error = accountProblem(error)
        return .none
      case let .success(account):
        AppLog.app.info("Signed in to RHOBEAR with=\(account.signedInWith ?? "?")")
        haptics.play(.success)
        state.emailSentTo = nil
        state.error = nil
        state.machines = nil
        state.credit = nil
        // A sign-out or deletion still out is the earlier account's: its answer changes nothing here.
        state.isSigningOut = false
        state.isDeleting = false
        state.$account.withLock { $0 = account }
        return refresh(&state)
      }

    case let .machinesLoaded(account, result):
      // Signed out, or in as someone else, since: not this account's list.
      guard state.account == account else { return .none }
      state.isLoadingMachines = false
      switch result {
      case let .success(machines):
        state.machines = machines
        return .none
      case let .failure(error):
        state.error = accountProblem(error)
        // Signed out from another device or expired: the saved signed-in servers can't connect either.
        return error.isSignedOut ? signedOut(&state) : .none
      }

    case .creditRequested:
      guard let account = state.account else { return .none }
      let client = client
      return .run { send in
        do throws(RhobearAccountError) {
          await send(.creditLoaded(account, .success(try await client.credit(account))))
        } catch {
          await send(.creditLoaded(account, .failure(error)))
        }
      }
      .cancellable(id: CancelID.credit, cancelInFlight: true)

    case let .creditLoaded(account, result):
      // Signed out, or in as someone else, since: not this account's credit.
      guard state.account == account else { return .none }
      switch result {
      case let .success(dollars):
        state.credit = .left(dollars)
        return .none
      case let .failure(error):
        state.credit = .unread
        return error.isSignedOut ? signedOut(&state) : .none
      }

    case let .machineTapped(machine):
      guard let account = state.account else { return .none }
      haptics.play(.tap)
      state.isPresented = false
      return .send(.delegate(.connect(client.server(machine, account))))

    case .signOutTapped:
      guard let account = state.account, !state.isSigningOut else { return .none }
      haptics.play(.tap)
      state.error = nil
      state.notice = nil
      state.isSigningOut = true
      let client = client
      return .run { send in
        do throws(RhobearAccountError) {
          try await client.signOut(account)
          await send(.signOutAnswered(account, nil))
        } catch {
          await send(.signOutAnswered(account, error))
        }
      }

    case let .signOutAnswered(account, error):
      // Signed out, or in as someone else, since: the answer isn't about the account on this phone now.
      guard state.account == account else { return .none }
      // Forgotten only once the session has ended, now or earlier: one that lives on is never shown as signed out.
      if let error, !error.isSignedOut {
        state.isSigningOut = false
        state.error = "You’re still signed in: RHOBEAR hasn’t confirmed the sign-out. Check your connection and try again."
        return .none
      }
      return signedOut(&state)

    case .deleteConfirmed:
      guard let account = state.account, !state.isDeleting else { return .none }
      state.isDeleting = true
      state.notice = nil
      state.error = nil
      let client = client
      return .run { send in
        do throws(RhobearAccountError) {
          await send(.deleted(account, .success(try await client.delete(account))))
        } catch {
          await send(.deleted(account, .failure(error)))
        }
      }

    case let .deleted(account, result):
      // Signed out, or in as someone else, since: the answer isn't about the account on this phone now.
      guard state.account == account else { return .none }
      state.isDeleting = false
      switch result {
      case let .failure(error):
        state.error = deletionProblem(error)
        return error.isSignedOut ? signedOut(&state) : .none
      case .success(false):
        state.notice = "Your account isn’t deleted yet. We’re stopping your billing or your server first. Try again in a few minutes."
        return .none
      case .success(true):
        AppLog.app.info("RHOBEAR account deleted")
        state.notice = "Your RHOBEAR account is deleted."
        return signedOut(&state)
      }

    case .plan, .delegate:
      return .none
    }
  }

  private func refresh(_ state: inout State) -> Effect<Action> {
    let client = client
    guard let account = state.account else {
      guard !state.isLoadingMethods else { return .none }
      state.isLoadingMethods = true
      return .run { send in
        do throws(RhobearAccountError) {
          await send(.optionsLoaded(.success(try await client.options())))
        } catch {
          await send(.optionsLoaded(.failure(error)))
        }
      }
    }
    state.isLoadingMachines = true
    let machines: Effect<Action> = .run { send in
      do throws(RhobearAccountError) {
        await send(.machinesLoaded(account, .success(try await client.machines(account))))
      } catch {
        await send(.machinesLoaded(account, .failure(error)))
      }
    }
    .cancellable(id: CancelID.machines, cancelInFlight: true)
    return storePlans.isOn ? .merge(machines, .send(.plan(.requested))) : machines
  }

  /// The browser or an emailed link came back with a sign-in's code, or why it failed.
  private func returned(_ url: URL, _ state: inout State) -> Effect<Action> {
    guard let callback = RhobearAccountClient.callback(url) else { return .none }
    let pending = state.pending
    switch callback {
    case let .failed(reason, handoff):
      // Only the sign-in this phone waits on can fail: a stray link (any app can open one) changes nothing.
      guard let pending, pending.handoff == handoff else { return .none }
      state.isPresented = true
      state.$pending.withLock { $0 = nil }
      state.isWorking = false
      state.error = returnProblem(reason)
      return .none
    case let .done(handoff, code):
      state.isPresented = true
      // A link from another phone or an older try: its secret isn't here, so it can't finish.
      guard let pending, pending.handoff == handoff else {
        state.error = otherSignInMessage
        return state.account == nil && state.methods == nil ? refresh(&state) : .none
      }
      state.isWorking = true
      state.error = nil
      let client = client
      return .run { send in
        do throws(RhobearAccountError) {
          let account = try await client.finish(handoff: handoff, code: code, secret: pending.secret)
          await send(.signInFinished(handoff: handoff, .success(account)))
        } catch {
          await send(.signInFinished(handoff: handoff, .failure(error)))
        }
      }
      .cancellable(id: CancelID.signIn, cancelInFlight: true)
    }
  }

  /// Forgets the session; `AppFeature` forgets every server it signed in.
  private func signedOut(_ state: inout State) -> Effect<Action> {
    state.$account.withLock { $0 = nil }
    state.$pending.withLock { $0 = nil }
    state.machines = nil
    state.credit = nil
    state.isLoadingMachines = false
    state.isDeleting = false
    state.isSigningOut = false
    state.plan = PlanFeature.State()
    let options: Effect<Action> = state.methods == nil ? refresh(&state) : .none
    return .merge(
      .cancel(id: CancelID.machines), .cancel(id: CancelID.credit), .send(.delegate(.signedOut)), options,
      .run { [connectors] _ in await connectors.forgetOurs() }
    )
  }
}

private let otherSignInMessage = "That sign-in link was started on another phone or an earlier try. Start again here."
private let expiredMessage = "That sign-in took too long and expired. Try again."

private func accountProblem(_ error: RhobearAccountError) -> String {
  switch error.code {
  case "network": "Couldn’t reach RHOBEAR. Check your connection and try again."
  case "sign_in_expired": expiredMessage
  default:
    error.isSignedOut
      ? "Your RHOBEAR sign-in ended. Sign in again to see your servers."
      : "Couldn’t finish with RHOBEAR (\(error.code)). Try again."
  }
}

/// The refusals of `DELETE /v1/account` a person can act on.
private func deletionProblem(_ error: RhobearAccountError) -> String {
  switch error.code {
  case "account_deletion_needs_a_sign_in_within_5_minutes":
    "To delete your account, sign out, sign in again, then delete within 5 minutes. This makes sure it’s you."
  case "apple_subscription_still_active":
    "You have a plan with the App Store. Cancel it there first, then delete your account."
  case "store_plan_still_renewing":
    "Your plan still renews. Cancel it where you got it first, then delete your account."
  case "network", "unauthorized":
    accountProblem(error)
  default:
    "Couldn’t delete your account. Try again, or write to support@rhobear.ai."
  }
}

/// The reasons the cloud's return link can carry.
private func returnProblem(_ reason: String) -> String {
  switch reason {
  case "expired": expiredMessage
  case "in_use": otherSignInMessage
  default: "Couldn’t finish signing in (\(reason)). Try again."
  }
}
