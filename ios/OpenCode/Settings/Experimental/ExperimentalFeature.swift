// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
/// Features still being tried out on phones: listed in Settings → Experimental,
/// off by default, and kept on this iPhone.
/// The cases are the whole list, in Settings order; `row` gives each one's
/// title, group, symbol and summary. Code reads one with
/// `@Dependency(\.experimentalFeatures)` or `@Shared(.experimental(.name))`.
/// Separate from Developer Mode, which uploads diagnostics.
nonisolated enum ExperimentalFeature: String, CaseIterable, Identifiable, Sendable {
  // Composer
  case agentSelection = "agent-selection"
  case shareSheetDictation = "share-sheet-dictation"
  // Calls
  case backgroundCallIntent = "background-call-intent"
  case voiceSessionDelegator = "voice-session-delegator"
  case shareScreenWithAgents = "share-screen-with-agents"
  case voiceCallMemory = "voice-call-memory"
  // Drawer
  case inboxSidebar = "inbox-sidebar"
  case sessionList = "session-list"
  case sessionLiveActivity = "session-live-activity"
  case soundEffects = "sound-effects"
  // Transcript
  case inAppBrowser = "in-app-browser"
  case nativeMermaid = "native-mermaid"
  case mediaCarousel = "media-carousel"

  private var row: Row {
    switch self {
    // On for everyone (`isShipped`).
    case .agentSelection: Row("Agent Selection", nil, "person.crop.circle")
    case .shareSheetDictation:
      Row("Share Sheet Dictation", .composer, "mic", "Dictate in the share sheet")
    // Starts the microphone with the app in the background.
    case .backgroundCallIntent:
      Row("Background Action Button Call", .calls, "button.programmable", "Calls start without opening the app", joinsAll: false)
    case .voiceSessionDelegator: Row("OpenRho Session Delegator", .calls, "bubble.left.and.bubble.right")
    // Sends a picture of the app to the agent.
    case .shareScreenWithAgents:
      Row("Share Screen with Agents", .calls, "rectangle.on.rectangle", "Agents may ask to see it", joinsAll: false)
    // Calls start from earlier calls and can search them.
    case .voiceCallMemory: Row("Call Memory", .calls, "brain.head.profile", "Calls remember earlier calls")
    case .inboxSidebar: Row("Inbox Sidebar", .drawer, "tray")
    case .sessionList: Row("Session List Options", .drawer, "list.bullet")
    case .sessionLiveActivity: Row("Session Live Activity", .drawer, "platter.filled.top.iphone", "Follow runs on the Lock Screen")
    // Settings › Sessions, in every build.
    case .soundEffects: Row("Sound Effects", nil, "speaker.wave.2.fill")
    case .inAppBrowser: Row("In-App Browser", .transcript, "safari")
    case .nativeMermaid:
      Row("Native Mermaid", .transcript, "point.3.connected.trianglepath.dotted", "Stream diagrams with Rune’s engine")
    case .mediaCarousel:
      Row("Media Carousel", .transcript, "rectangle.stack", "Horizontal carousels and fullscreen filmstrip scrubber")
    }
  }

  var id: String { rawValue }
  var title: String { row.title }
  /// The Settings › Experimental section it sits in; nil for a switch that
  /// lives on another Settings page.
  var group: ExperimentalGroup? { row.group }
  var systemImage: String { row.systemImage }
  /// A few words under the title, only when they add something to it.
  var summary: String? { row.summary }
  /// All Experiments switches it. False for experiments that ask for a
  /// permission or share data, or add a control to every composer, which
  /// stay a choice of their own, and for switches outside the pane.
  var joinsAll: Bool { row.joinsAll && group != nil }

  /// On for everyone, with no switch. It keeps its case so a reducer test can leave it out.
  var isShipped: Bool { self == .agentSelection }

  /// Whether this experiment is on in a view (`@Shared(.experimental(self))`
  /// or `OPENCODE_LAB_EXPERIMENTS` in DEBUG/PERF lab runs).
  /// False in the App Store build, which has no Experimental page, unless it has left that page.
  func isActive(_ stored: Bool) -> Bool {
    if isShipped { return true }
#if APP_STORE
    return group == nil && stored
#else
#if DEBUG || PERF
    if ExperimentalFeatures.labEnabled.contains(self) { return true }
#endif
    return stored
#endif
  }

  private struct Row {
    let title: String
    let group: ExperimentalGroup?
    let systemImage: String
    let summary: String?
    let joinsAll: Bool

    init(_ title: String, _ group: ExperimentalGroup?, _ systemImage: String, _ summary: String? = nil, joinsAll: Bool = true) {
      self.title = title
      self.group = group
      self.systemImage = systemImage
      self.summary = summary
      self.joinsAll = joinsAll
    }
  }
}
