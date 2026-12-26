import ComposableArchitecture
import Foundation

/// The first start: who we are, short scenes, then how to begin, before
/// anything is paired; and the three tabs the app keeps afterwards (Chat, Look
/// Around, You). Pairing itself stays the onboarding's: `Request.scan` hands
/// over to its scanner (`AppFeature+Start.swift`).
@Reducer
struct StartFeature {
  nonisolated enum Page: Int, Equatable, Sendable { case open, show, choose, signIn, connect, link, may, say }
  nonisolated enum Way: Equatable, Sendable { case signIn, connect, look }
  nonisolated enum Scene: Int, CaseIterable, Equatable, Sendable { case job, tools, models, keep, hands, server }
  /// With a computer the bar has Home, Chat, Rho and Code, and `thread` is the chat itself;
  /// `look` and `you` are pages reached from Everything. Without one, `chat` is the sample chat.
  nonisolated enum Tab: Equatable, Sendable { case thread, home, chat, rho, code, look, you }

  @ObservableState
  struct State: Equatable {
    var page = Page.open
    var scene = Scene.job
    /// The tool whose sample stands in the scenes.
    var tool = "imagine"
    /// Which sample of a tool shows; the one that fits their job until another is asked for.
    var samples: [String: Int] = [:]
    var brain = "ours"
    /// Counts the taps on the laptop, so each one plays its message again.
    var sent = 0
    var tab = Tab.thread
    /// The 1.2 bar; set at launch. A lab launch keeps the chat as it was.
    var usesBar = false
    /// How they want to start, followed after the last step.
    var way = Way.signIn
    /// What the phone has said yes to.
    var allowed: Set<StartPermission> = []
    /// Where the open chat was opened from: Back goes there.
    var cameFrom = Tab.home
    /// Everything, the folder over the Magic Board, is open.
    var isFolderOpen = false
    /// The cards the person put in the bar, two at most.
    @Shared(.barPins) var pins: [String]
    /// No computer yet, but looking around: the tabs show in place of the first start.
    var isLookingAround: Bool
    /// You, About you, open.
    var isAboutOpen = false
    /// Look Around: one of our tools, or nil for the whole catalog.
    var shelf: String?
    var kind: StartCatalog.Kind?
    var query = ""
    var openCard: String?
    @Shared(.startAnswers) var answers: StartAnswers

    init() {
      isLookingAround = false
      isLookingAround = answers.lookedAround
    }

    /// The chat is what shows, not a page over it.
    var showsChat: Bool { tab == .thread || (!usesBar && tab == .chat) }

    /// Which sample of `tool` shows.
    func sampleIndex(_ tool: String, in catalog: StartCatalog) -> Int {
      let last = max(0, catalog.samples(of: tool).count - 1)
      return min(max(0, samples[tool] ?? catalog.fitting(tool, job: answers.job)), last)
    }
  }

  nonisolated enum Request: Equatable, Sendable {
    case scan
    case enterAddress
    /// A new session with the text in the message box, for the person to send.
    case ask(String)
    /// The computers: the list, or how to connect the first one.
    case computers
    case settings
    /// A new chat from the bar's message box.
    case newChat(ChatSide)
    case session(String)
    /// A call on the chat behind the bar.
    case talk
    case voicePage
    /// The side menu, from a page of the bar.
    case menu
    case signOut
    case signIn
  }

  enum Action: Equatable {
    case go(Page)
    case next
    case back
    case jobPicked(String)
    case toolPicked(String)
    case samplePicked(tool: String, index: Int)
    case viewPicked(String)
    case modePicked(AppearanceColorScheme)
    case aboutTapped(Bool)
    case brainPicked(String)
    case messageSent
    case handTapped(String)
    case lookAroundTapped
    case tabPicked(Tab)
    case backTapped
    case wayPicked(Way)
    case skipTapped
    case permissionTapped(StartPermission)
    case permissionAnswered(StartPermission, Bool)
    case folderTapped(Bool)
    case pinTapped(String)
    case cardOpened(String)
    case shelfPicked(String?)
    case kindPicked(StartCatalog.Kind?)
    case queryChanged(String)
    case cardTapped(String?)
    case asked(Request)
    /// A computer has heard these answers.
    case told(String, StartAnswers)
  }

  @Dependency(\.haptics) var haptics
  @Dependency(\.startPermission) var startPermission

  var body: some Reducer<State, Action> {
    Reduce(core)
  }

  private func core(into state: inout State, action: Action) -> Effect<Action> {
    switch action {
    case let .go(page):
      state.page = page
      if page == .show { state.scene = .job }
      state.isLookingAround = false

    case .next where state.usesBar:
      switch state.page {
      case .show: state.page = .choose
      case .choose: state.page = .may
      case .may: state.page = .say
      default: follow(&state)
      }

    case let .wayPicked(way):
      state.way = way
      haptics.play(.selection)

    case .skipTapped:
      // Before the choice there is nothing to follow yet.
      if state.page == .show { state.page = .choose } else { follow(&state) }

    case let .permissionTapped(permission):
      return .run { [startPermission] send in
        await send(.permissionAnswered(permission, startPermission(permission)))
      }

    case let .permissionAnswered(permission, isAllowed):
      if isAllowed { state.allowed.insert(permission) }

    case .next:
      if let next = Scene(rawValue: state.scene.rawValue + 1) { state.scene = next } else { state.page = .choose }

    case .back:
      goBack(&state)

    case let .jobPicked(id):
      answer(&state) { $0.job = id }
      // Its samples start over at the ones that fit.
      state.samples = [:]
      haptics.play(.selection)

    case let .viewPicked(id):
      answer(&state) { $0.view = id }
      haptics.play(.selection)

    case let .modePicked(mode):
      @Shared(.appearanceColorScheme) var appearanceColorScheme = .system
      $appearanceColorScheme.withLock { $0 = mode }
      haptics.play(.selection)

    case let .aboutTapped(isOpen):
      state.isAboutOpen = isOpen

    case let .toolPicked(id):
      state.tool = id
      haptics.play(.selection)

    case let .samplePicked(tool, index):
      state.samples[tool] = index

    case let .brainPicked(id):
      state.brain = id
      haptics.play(.selection)

    case .messageSent:
      state.sent += 1

    case let .handTapped(name):
      state.$answers.withLock { answers in
        if let index = answers.hands.firstIndex(of: name) { answers.hands.remove(at: index) } else { answers.hands.append(name) }
      }
      haptics.play(.selection)

    case .lookAroundTapped:
      state.$answers.withLock { $0.lookedAround = true }
      state.isLookingAround = true
      state.tab = .look
      state.openCard = nil

    case let .tabPicked(tab):
      // The tab already showing goes back to its start.
      if tab == state.tab {
        state.openCard = nil
        state.isAboutOpen = false
      }
      state.tab = tab
      state.isFolderOpen = false

    case .backTapped:
      state.tab = state.cameFrom

    case let .folderTapped(isOpen):
      state.isFolderOpen = isOpen
      haptics.play(.selection)

    case let .pinTapped(id):
      state.$pins.withLock { $0 = BarPins.toggled(id, in: $0) }
      haptics.play(.selection)

    case let .cardOpened(id):
      state.isFolderOpen = false
      switch id {
      case "projects": state.tab = .code
      case "you": state.tab = .you
      default:
        state.tab = .look
        state.shelf = nil
        state.kind = nil
        state.openCard = id == "look" ? nil : id
      }

    case let .shelfPicked(id):
      state.shelf = id
      state.openCard = nil
      haptics.play(.selection)

    case let .kindPicked(kind):
      state.kind = kind
      haptics.play(.selection)

    case let .queryChanged(text):
      state.query = text

    case let .cardTapped(id):
      state.openCard = id

    case .asked(.ask):
      state.tab = .chat
      state.openCard = nil

    case .asked:
      break

    case let .told(server, heard):
      guard state.answers.job == heard.job, state.answers.view == heard.view else { break }
      state.$answers.withLock { _ = $0.told.insert(server) }
    }
    return .none
  }

  /// The way the person picked, after the last step.
  private func follow(_ state: inout State) {
    switch state.way {
    case .signIn: state.page = .signIn
    case .connect: state.page = .connect
    case .look:
      state.$answers.withLock { $0.lookedAround = true }
      state.isLookingAround = true
      state.tab = .look
      state.openCard = nil
    }
  }

  private func goBack(_ state: inout State) {
    switch state.page {
    case .open:
      break
    case .show:
      if let earlier = Scene(rawValue: state.scene.rawValue - 1) { state.scene = earlier } else { state.page = .open }
    case .choose:
      state.page = .show
      state.scene = state.usesBar ? .job : .server
    case .may:
      state.page = .choose
    case .say:
      state.page = .may
    case .signIn, .connect:
      // From the tabs, back to them.
      if state.answers.lookedAround { state.isLookingAround = true } else { state.page = .choose }
    case .link:
      state.page = .connect
    }
  }

  /// Said again under You, it replaces what the computers have heard.
  private func answer(_ state: inout State, _ change: (inout StartAnswers) -> Void) {
    let replaces = state.isAboutOpen
    state.$answers.withLock { answers in
      change(&answers)
      answers.replaces = answers.replaces || replaces
      answers.told = []
    }
  }
}
