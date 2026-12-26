// OpenRho origin: new file. What Rho wants to send or stop waits on the call's card for the person's tap.
import ComposableArchitecture
import SwiftUI

/// The exact chat and words, asked before anything is sent or stopped.
nonisolated struct RhoOmniAsk: Equatable, Sendable {
  var callID: String
  var name: String
  var arguments: RealtimeJSON
  /// The chat's title; for a new chat, its folder's name.
  var chat: String

  var words: String? { Self.said("message", in: arguments) }

  var title: String {
    switch name {
    case "chats.stop": "Stop “\(chat)”?"
    case "chats.start": "Start a chat in \(chat)?"
    default: "Send to “\(chat)”?"
    }
  }

  var action: String {
    switch name {
    case "chats.stop": "Stop"
    case "chats.start": "Start"
    default: "Send"
    }
  }

  /// What Rho is told at once: he waits only seconds, the person takes their time.
  static let waiting = """
  {"status":"waiting_for_confirmation","note":"Nothing is sent or stopped yet. The phone shows them the chat and the exact words; they have to tap the button."}
  """

  /// The tapped yes runs under this name; Rho's own request is already answered.
  static let confirmed = "confirmed_"

  /// Sending and stopping wait for the tap. A request that lacks its chat or words goes on as it is, and fails in words.
  static func needsYes(_ name: String, arguments: RealtimeJSON) -> Bool {
    switch name {
    case "chats.send": said("chat", in: arguments) != nil && said("message", in: arguments) != nil
    case "chats.stop": said("chat", in: arguments) != nil
    case "chats.start": said("message", in: arguments) != nil
    default: false
    }
  }

  static func said(_ key: String, in arguments: RealtimeJSON) -> String? {
    guard let value = arguments[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    return value
  }
}

/// The ask's row on the call's card.
struct RhoOmniAskCard: View {
  let store: StoreOf<VoiceFeature>
  let ask: RhoOmniAsk

  var body: some View {
    VoiceCallRowContent(
      systemImage: ask.name == "chats.stop" ? "stop.circle" : "paperplane", title: ask.title, detail: ask.words, detailLines: 12,
      spoken: ["Needs your input.", ask.title, ask.words].compactMap(\.self).joined(separator: " ")
    ) {
      VoiceCallRowIconButton(systemImage: "xmark", label: "Not now") { store.send(.rhoAskAnswered(false)) }
        .accessibilityIdentifier("voice-rho-ask-not-now")
      VoiceCallRowPrimaryButton(title: ask.action) { store.send(.rhoAskAnswered(true)) }
        .accessibilityIdentifier("voice-rho-ask-yes")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("voice-rho-ask")
  }
}
