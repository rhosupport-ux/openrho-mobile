import ComposableArchitecture
import SwiftUI

/// What a running thought can be asked (`think` of the interrupt route, OpenRho 2.6 on).
nonisolated enum OpenCodeThinkingAsk: String, Sendable {
  /// Stop thinking and answer with what there is.
  case answer
  /// Think again, one level lower.
  case less

  /// An older server would only stop the turn, so one that doesn't say its version isn't asked.
  static func isTaken(by version: String?) -> Bool {
    let parts = (version ?? "").split(separator: ".").map { Int($0) }
    guard parts.count >= 3, let major = parts[0], let minor = parts[1] else { return false }
    return major > 2 || major == 2 && minor >= 6
  }
}

/// Answer Now, Think Less and Keep Going under a thought that has gone on for `after`. Offered once per thought.
nonisolated struct ThinkingOffer: Equatable, Sendable {
  var thoughtID: String
  var canThinkLess: Bool
  var isAnswered = false

  static let after: Duration = .seconds(180)
}

extension SessionFeature.State {
  /// A lower level than the one in use, as the server lists them: from least to most thinking.
  var canThinkLess: Bool {
    guard let inUse = session?.model ?? currentModel, let model = models.first(where: { $0.matches(inUse) }),
          let level = inUse.variant.flatMap({ $0 == "default" ? nil : $0 }) ?? model.defaultVariant,
          let place = model.variants.firstIndex(of: level) else { return false }
    return place > 0
  }

  /// The offer to show now: its thought still runs and nobody has answered it.
  var openThinkingOffer: ThinkingOffer? {
    guard let offer = thinkingOffer, !offer.isAnswered, isRunning, offer.thoughtID == liveThought?.id else { return nil }
    return offer
  }
}

extension SessionFeature {
  /// Starts or ends the wait for a thought that may run long; the same thought keeps the one it has.
  func timeThought(_ thought: LiveThought?, after previous: LiveThought?, server: OpenCodeServer) -> Effect<Action> {
    guard thought?.id != previous?.id else { return .none }
    guard let id = thought?.id else { return .cancel(id: CancelID.longThought) }
    return .run { [clock, openCodeClient] send in
      try await clock.sleep(for: ThinkingOffer.after)
      if await openCodeClient.takesThinkingAsks(server) { await send(.thinkingRanLong(thoughtID: id)) }
    }
    .cancellable(id: CancelID.longThought, cancelInFlight: true)
  }

  func thinkingAsked(_ ask: OpenCodeThinkingAsk?, thoughtID: String, in state: inout State) -> Effect<Action> {
    guard let sessionID = state.session?.id, let offer = state.openThinkingOffer, offer.thoughtID == thoughtID, !state.isInterrupting
    else { return .none }
    haptics.play(.tap)
    state.thinkingOffer?.isAnswered = true
    guard let ask else { return .none }
    return .run { [openCodeClient, server = state.server] send in
      do throws(OpenCodeClientError) {
        // False means the thought was over by then: the answer is already coming.
        _ = try await openCodeClient.askThinking(server, sessionID, ask)
      } catch {
        await send(.thinkingAskFailed(sessionID: sessionID, thoughtID: thoughtID))
      }
    }
  }

  func thinkingAskFailed(sessionID: String, thoughtID: String, in state: inout State) -> Effect<Action> {
    guard state.session?.id == sessionID, state.thinkingOffer?.thoughtID == thoughtID else { return .none }
    state.thinkingOffer?.isAnswered = false
    haptics.play(.error)
    appendInfo(&state, "Couldn’t reach the model. It goes on thinking.")
    return .none
  }
}

/// Below the Working line it speaks of. A narrow phone or large text stacks the choices, never cuts them.
struct ThinkingOfferRow: View {
  var offer: ThinkingOffer
  var ask: (OpenCodeThinkingAsk?) -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 20) {
        title
        choices
      }
      VStack(alignment: .leading, spacing: 0) {
        title
        HStack(spacing: 20) { choices }
      }
      VStack(alignment: .leading, spacing: 0) {
        title
        choices
      }
    }
    .font(TranscriptMetrics.metaFont(weight: .medium, dynamicTypeSize: dynamicTypeSize))
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("thinking-offer")
  }

  private var title: some View {
    Text("Still thinking.")
      .font(TranscriptMetrics.metaFont(dynamicTypeSize: dynamicTypeSize))
      .foregroundStyle(ThemePalette.secondaryText)
      .lineLimit(1)
  }

  @ViewBuilder private var choices: some View {
    choice("Answer Now", .answer)
    if offer.canThinkLess { choice("Think Less", .less) }
    choice("Keep Going", nil)
  }

  private func choice(_ label: String, _ ask: OpenCodeThinkingAsk?) -> some View {
    Button { self.ask(ask) } label: {
      Text(label).lineLimit(1).openCodeTapTarget()
    }
    .buttonStyle(.plain)
    .foregroundStyle(ThemePalette.text)
  }
}
