// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import Foundation
import Synchronization

/// Where Siri, Shortcuts, the Action button, Control Center, quick actions,
/// Spotlight and `opencode://` links take you. Every surface makes one of
/// these, and `AppFeature` routes it like a tapped notification.
/// Compiled into the app and the widgets extension, which needs nothing else
/// from the app: its controls' intents only post one of these.
nonisolated struct SystemAction: Equatable, Sendable {
  enum Destination: Equatable, Sendable {
    /// The session you'd see on opening the app: the last viewed, else the newest.
    case lastViewed
    case session(String)
    /// A New Chat draft, in a project when one is named.
    case draft(projectID: String?)
    /// A New Chat draft with words from a web page typed in, never sent.
    case words(String)
    /// Mail on this iPhone, from its notice. It needs no server.
    case mail
    /// One of the person's own terminals: `SessionDirectory.serverKey(for:)` of its computer and the `key` of its tile.
    /// It asks its own computer, so the one in use stays.
    case terminal(server: String, key: String)
  }

  /// Which surface made it, for the call trigger log line.
  enum Origin: Equatable, Sendable {
    /// Start Voice Call: Siri, Shortcuts, the Action button or Back Tap.
    case shortcut
    /// Start Voice Call in Background.
    case backgroundShortcut
    /// A Control Center or Lock Screen control.
    case control
    /// A Home Screen quick action.
    case quickAction
    /// Links, Spotlight, entities.
    case other
  }

  /// `SessionDirectory.serverKey(for:)`; nil means the server on screen.
  var serverKey: String?
  var destination: Destination
  /// Starts a voice call there through the call button's own path.
  var startsCall = false
  /// The app stays in the background: the call starts without its view
  /// appearing (a background Start Voice Call intent, which has already
  /// shown the call's Live Activity).
  var startsInBackground = false
  var origin = Origin.other
}

// MARK: Links

nonisolated extension SystemAction {
  static let urlScheme = OpenRhoIdentity.urlScheme

  /// `openrho://session/<id>?server=<key>` and
  /// `openrho://new-session?server=<key>&project=<id>` or `openrho://new-session?prompt=<words>`,
  /// the words percent-encoded plain text. Links only open: a web page must
  /// never be able to start a call or send a message.
  init?(url: URL) {
    guard url.scheme?.lowercased() == Self.urlScheme,
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    let query = Dictionary(
      (components.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
      uniquingKeysWith: { first, _ in first }
    )
    let path = url.pathComponents.filter { $0 != "/" }
    switch url.host?.lowercased() {
    case "session":
      guard path.count == 1, !path[0].isEmpty else { return nil }
      self.init(serverKey: query["server"], destination: .session(path[0]))
    case "last-session":
      self.init(serverKey: query["server"], destination: .lastViewed)
    case "new-session":
      if let words = query["prompt"].flatMap(Self.words) {
        self.init(serverKey: query["server"], destination: .words(words))
        return
      }
      self.init(serverKey: query["server"], destination: .draft(projectID: query["project"]))
    default:
      return nil
    }
  }

  /// Names one chat and its computer: what the computer's QR code for a chat holds.
  var isChatLink: Bool {
    guard case .session = destination, !startsCall, let serverKey else { return false }
    return serverKey.count == 12 && serverKey.allSatisfy { $0.isHexDigit }
  }

  /// The text of a scanned or pasted code, when it is a chat's.
  init?(chatLink text: String) {
    guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let action = SystemAction(url: url), action.isChatLink else { return nil }
    self = action
  }

  static let wordsLimit = 2_000

  /// What a page may type into the message box: visible text, up to `wordsLimit`.
  private static func words(_ text: String) -> String? {
    let visible = text.unicodeScalars.filter { scalar in
      if scalar == "\n" || scalar == "\u{200C}" || scalar == "\u{200D}" { return true }
      switch scalar.properties.generalCategory {
      case .control, .format, .privateUse, .surrogate, .unassigned: return false
      default: return true
      }
    }
    let words = String(String.UnicodeScalarView(visible)).trimmingCharacters(in: .whitespacesAndNewlines)
    return words.isEmpty || words.count > wordsLimit ? nil : words
  }
}

// MARK: Delivery

/// Carries actions from intents (which run in the app's process) and the
/// app delegate to `AppFeature`. Actions posted before anything listens
/// (an intent that launched the app) wait for the first listener.
nonisolated final class SystemActionInbox: Sendable {
  static let shared = SystemActionInbox()

  private struct State {
    var waiting: [SystemAction] = []
    var listener: (id: UUID, continuation: AsyncStream<SystemAction>.Continuation)?
  }

  private let state = Mutex(State())

  /// Whether the app is already listening: it launched with its UI, so an
  /// action can route without the app coming to the foreground.
  var isListening: Bool {
    state.withLock { $0.listener != nil }
  }

  func post(_ action: SystemAction) {
    state.withLock { state in
      if case .enqueued = state.listener?.continuation.yield(action) { return }
      state.listener = nil
      state.waiting.append(action)
    }
  }

  /// The newest stream replaces any earlier one and first receives what was waiting.
  func actions() -> AsyncStream<SystemAction> {
    let (stream, continuation) = AsyncStream<SystemAction>.makeStream()
    let id = UUID()
    continuation.onTermination = { [weak self] _ in
      self?.state.withLock { state in
        if state.listener?.id == id { state.listener = nil }
      }
    }
    // Finished outside the lock: its termination handler takes the lock.
    let replaced = state.withLock { state in
      let replaced = state.listener?.continuation
      state.listener = (id, continuation)
      for action in state.waiting { continuation.yield(action) }
      state.waiting = []
      return replaced
    }
    replaced?.finish()
    return stream
  }
}
