import ComposableArchitecture
import Foundation

/// What the first start and the tabs (`StartFeature`) ask of the app: the
/// scanner, the account, the computers, a session; and telling a computer what
/// the person said about themself.
extension AppFeature {
  var startRequests: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .account(action):
        guard state.showsStart, state.start.page == .signIn else { return .none }
        // The page itself shows the ways in and what went wrong; the account's computers come next.
        state.account.isPresented = false
        guard case .signInFinished(_, .success) = action, state.account.account != nil else { return .none }
        return .send(.start(.go(.connect)))

      case let .start(.asked(request)):
        return answer(request, &state)

      default:
        return .none
      }
    }
  }

  private func answer(_ request: StartFeature.Request, _ state: inout State) -> Effect<Action> {
    let hasHome = state.home != nil
    return switch request {
    case .scan: .send(.resonance(.scanTapped))
    case .enterAddress: .send(.resonance(.addManuallyTapped))
    case let .ask(text): hasHome ? .send(.home(.newSessionAsked(text))) : .none
    case .computers: .send(hasHome ? .home(.serversRequested) : .start(.go(.connect)))
    case .settings: hasHome ? .send(.home(.settingsTapped)) : .none
    case .signOut: .send(.account(.signOutTapped))
    case .signIn: .send(hasHome ? .account(.opened) : .start(.go(.signIn)))
    }
  }

  /// Around the whole app: a computer that hasn't heard the answers is told,
  /// and whatever opens a session or a computer brings Chat to the front.
  func watchingStart<Base: Reducer<State, Action>>(_ base: Base) -> Reduce<State, Action> {
    Reduce { state, action in
      let news = state.startNews
      let shown = state.shownChat
      let effect = base._reduce(into: &state, action: action)
      if let now = state.shownChat, now != shown, state.start.tab != .chat { state.start.tab = .chat }
      guard let fresh = state.startNews, fresh != news else { return effect }
      return .merge(effect, tell(fresh))
    }
  }

  /// A computer that can't be told now (older, or gone) is told when the app next opens it.
  private func tell(_ news: State.StartNews) -> Effect<Action> {
    let client = openCodeClient
    return .run { send in
      do throws(OpenCodeClientError) {
        try await client.tellAboutYou(news.server, news.answers)
        await send(.start(.told(news.server.persistenceID, news.answers)))
      } catch {
        AppLog.app.info("about you not told, the next time it opens")
      }
    }
  }
}

extension AppFeature.State {
  /// Answers the open computer hasn't heard yet.
  nonisolated struct StartNews: Equatable, Sendable {
    var server: OpenCodeServer
    var answers: StartAnswers
  }

  var startNews: StartNews? {
    let answers = start.answers
    guard answers.job != nil || answers.view != nil, let server = home?.server,
          !answers.told.contains(server.persistenceID) else { return nil }
    return StartNews(server: server, answers: answers)
  }

  /// The computer and session Chat shows.
  var shownChat: [String]? { home.map { [$0.server.persistenceID, $0.sessionDetail?.session?.id ?? ""] } }

  private var isAtOpening: Bool {
    showsResonance && resonanceScreen.page == .onboarding && pendingPairing == nil && !resonance.isManualOpen
  }

  /// The first start's own pages, over the opening; the scanner and what follows stay the onboarding's.
  var showsStart: Bool { isAtOpening && !start.isLookingAround && start.page != .open }

  /// The tabs without a computer.
  var looksAround: Bool { isAtOpening && start.isLookingAround }
}
