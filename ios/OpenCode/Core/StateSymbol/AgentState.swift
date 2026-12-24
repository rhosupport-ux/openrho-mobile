import Foundation

/// What an agent is doing, and why it is quiet. Not known is nil, never a guess.
nonisolated enum AgentState: Equatable, Sendable {
  case done
  case pullRequestOpen
  case merged
  case needsYou
  case sleeps(waitingFor: String?)
  case works
  case brokeOff(why: String?)

  /// The drawing's name in `shared/state-symbols/state-symbols.json`.
  var symbol: String {
    switch self {
    case .done: "done"
    case .pullRequestOpen: "pr-open"
    case .merged: "merged"
    case .needsYou: "needs-you"
    case .sleeps: "sleeps"
    case .works: "works"
    case .brokeOff: "broke-off"
    }
  }

  var words: String {
    switch self {
    case .done: "Done"
    case .pullRequestOpen: "Pull request open"
    case .merged: "Merged"
    case .needsYou: "Needs you"
    case let .sleeps(what): what.map { "Waiting for \($0)" } ?? "Waiting"
    case .works: "Working"
    case let .brokeOff(why): why.map { "Stopped: \($0)" } ?? "Stopped"
    }
  }
}

extension AgentState {
  /// An open question or a run this phone sees comes first; then the
  /// computer's own word, which a pushed branch makes more exact.
  init?(waitsForYou: Bool, isRunning: Bool, reported: ReportedState?, pushed: PushedSign?, timeZone: TimeZone = .current) {
    if waitsForYou { self = .needsYou; return }
    if isRunning { self = .works; return }
    guard let reported else { return nil }
    switch reported.name {
    case "needs-you": self = .needsYou
    case "works": self = .works
    case "broke-off": self = .brokeOff(why: Self.why(reported.reason))
    case "sleeps": self = .sleeps(waitingFor: Self.wait(reported, timeZone: timeZone))
    case "done":
      self = switch pushed {
      case .live, .merged: .merged
      case .draft, .needsWork, .checksRunning, .approved, .open: .pullRequestOpen
      case .closed, .pushed, nil: .done
      }
    default: return nil
    }
  }

  private static func why(_ reason: String?) -> String? {
    switch reason {
    case "credit": "no credit"
    case "limit": "limit reached"
    case "error": "an error"
    default: nil
    }
  }

  private static func wait(_ reported: ReportedState, timeZone: TimeZone) -> String? {
    let what: String? = switch reported.reason {
    case "timer": "a timer"
    case "limit": "its limit"
    case "agent": "another agent"
    default: nil
    }
    guard let what else { return nil }
    guard let until = reported.until.map({ Date(timeIntervalSince1970: $0 / 1000) }) else { return what }
    var style = Date.FormatStyle(date: .omitted, time: .shortened)
    style.timeZone = timeZone
    return "\(what), until \(until.formatted(style))"
  }
}
