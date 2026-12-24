import ComposableArchitecture
import Foundation

/// Settings › Sessions › Thinking: how a model's thoughts show. The raw values are the account's (`thinking`).
nonisolated enum ThinkingView: String, CaseIterable, Codable, Sendable {
  case open, folded, hidden

  var title: String {
    switch self {
    case .open: "Always Open"
    case .folded: "Folded"
    case .hidden: "Hidden"
    }
  }
}

extension SharedKey where Self == AppStorageKey<ThinkingView>.Default {
  /// Folded by default; the account keeps it the same on every device.
  nonisolated static var thinkingView: Self {
    Self[.appStorage("thinking-view"), default: .folded]
  }
}

extension SharedKey where Self == AppStorageKey<Bool>.Default {
  /// `thinkingView` was changed here and the account doesn't have it yet.
  nonisolated static var thinkingViewUnsent: Self {
    Self[.appStorage("thinking-view-unsent"), default: false]
  }
}
