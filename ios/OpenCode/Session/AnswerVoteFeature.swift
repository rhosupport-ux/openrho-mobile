import ComposableArchitecture
import SwiftUI

/// Under a thumb down: what was wrong, sent to RHOBEAR when its own model
/// wrote the answer, and Try Again.
@Reducer
struct AnswerVoteFeature {
  /// One of RHOBEAR's own models, as the cloud knows it and as the person does.
  struct Model: Equatable {
    var id: String
    var name: String
  }

  enum Sending: Equatable { case idle, underway, sent, failed }

  @ObservableState
  struct State: Equatable, Identifiable {
    /// The reply's transcript ID.
    let id: String
    let answer: String
    /// Nil when nobody would hear it: another maker's model, or no RHOBEAR
    /// account on this phone. Then the thumb stays here.
    let model: Model?
    var reason = ""
    var includesAnswer = false
    var sending = Sending.idle

    var answerFits: Bool { AnswerNote.text(reason: reason, answer: answer).utf16.count <= AnswerNote.limit }
    var note: String { AnswerNote.text(reason: reason, answer: includesAnswer && answerFits ? answer : nil) }
    var canSend: Bool { model != nil && !note.isEmpty && sending != .underway && sending != .sent }
  }

  enum Action: Equatable {
    case reasonChanged(String)
    case includeChanged(Bool)
    case sendTapped
    case sendFinished(arrived: Bool)
    /// The session's own: it asks the model again.
    case tryAgainTapped
  }

  @Dependency(\.rhobearAccount) private var rhobearAccount

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .reasonChanged(reason):
        if state.sending != .underway { state.reason = String(reason.prefix(AnswerNote.reasonLimit)) }
        return .none
      case let .includeChanged(includes):
        if state.sending != .underway { state.includesAnswer = includes }
        return .none
      case .sendTapped:
        guard state.canSend, let model = state.model else { return .none }
        @Shared(.rhobearAccount) var account
        guard let signedIn = account else {
          state.sending = .failed
          return .none
        }
        state.sending = .underway
        let note = state.note
        let client = rhobearAccount
        return .run { send in
          // Its own task: once sent it finishes, even if the sheet goes.
          let arrived: Void? = try? await Task { try await client.note(signedIn, model: model.id, text: note) }.value
          await send(.sendFinished(arrived: arrived != nil))
        }
      case let .sendFinished(arrived):
        state.sending = arrived ? .sent : .failed
        return .none
      case .tryAgainTapped:
        return .none
      }
    }
  }

  /// The message Try Again sends. The answer's first line says which one is
  /// meant: an older one can be voted on too.
  static func retryPrompt(answer: String, reason: String) -> String {
    let first = answer.trimmingCharacters(in: .whitespacesAndNewlines).prefix { !$0.isNewline }.prefix(200)
    return ["Please try that answer again.", "> \(first)", reason.trimmingCharacters(in: .whitespacesAndNewlines)]
      .filter { !$0.isEmpty }.joined(separator: "\n\n")
  }
}

extension SessionFeature {
  /// Keeps the thumb and tells RHOBEAR when its own model wrote the answer.
  /// The same thumb again takes it back; down always asks why.
  func voteTapped(entryID: String, text: String, vote: AnswerVote, in state: inout State) -> Effect<Action> {
    guard !text.isEmpty else { return .none }
    haptics.play(.tap)
    let replyID = String(entryID.trimmingPrefix("reply-end-"))
    @Shared(.answerVotes) var votes
    @Shared(.rhobearAccount) var account
    let old = votes[replyID]
    let new = vote == old && vote == .up ? nil : vote
    $votes.withLock { $0[replyID] = new }
    let writer = account == nil ? nil : state.writer(ofReply: replyID).flatMap { $0.providerID == AnswerNote.provider ? $0 : nil }
    if new == .down {
      state.answerVote = AnswerVoteFeature.State(
        id: replyID, answer: text, model: writer.map { .init(id: $0.id, name: state.modelName(of: $0)) }
      )
    }
    guard let signedIn = account, let writer, new != old else { return .none }
    @Dependency(\.rhobearAccount) var client
    // A thumb that doesn't arrive costs the person nothing: no message.
    return .run { [client] _ in _ = try? await Task { try await client.vote(signedIn, model: writer.id, vote: new) }.value }
  }

  /// It waits for a run to end, so it interrupts nothing.
  func tryAnswerAgain(in state: inout State) -> Effect<Action> {
    guard let sheet = state.answerVote, state.session != nil else { return .none }
    state.answerVote = nil
    haptics.play(.tap)
    return submit(
      messageID: serverID.messageID(), text: AnswerVoteFeature.retryPrompt(answer: sheet.answer, reason: sheet.reason),
      attachments: [], files: [], delivery: .queue, isRetry: false, in: &state
    )
  }
}

/// The sheet under a thumb down, over the session.
struct AnswerVoteSheet: ViewModifier {
  @Bindable var store: StoreOf<SessionFeature>

  func body(content: Content) -> some View {
    content.sheet(item: $store.scope(\.answerVote, action: \.answerVote)) { AnswerVoteView(store: $0) }
  }
}

struct AnswerVoteView: View {
  @Bindable var store: StoreOf<AnswerVoteFeature>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("What was wrong? (optional)", text: $store.reason.sending(\.reasonChanged), axis: .vertical)
            .accessibilityIdentifier("answer-vote-reason")
          Button("Try Again") { store.send(.tryAgainTapped) }
            .accessibilityIdentifier("answer-vote-retry")
        }
        if let model = store.model { report(model) }
      }
      .disabled(store.sending == .underway)
      .navigationTitle("Bad Answer")
      .screenName("Bad Answer")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Done") { dismiss() }.accessibilityIdentifier("answer-vote-close")
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  @ViewBuilder
  private func report(_ model: AnswerVoteFeature.Model) -> some View {
    if store.sending == .sent {
      Section { Label("Sent. Thank you.", systemImage: "checkmark.circle") }
    } else {
      Section {
        if store.answerFits {
          Toggle("Include the Answer", isOn: $store.includesAnswer.sending(\.includeChanged))
            .accessibilityIdentifier("answer-vote-include")
        } else {
          Text("The answer is too long to send with it.").foregroundStyle(.secondary)
        }
        if store.sending == .failed {
          Label("It did not go through. Check your connection and try again.", systemImage: "exclamationmark.triangle")
            .foregroundStyle(ThemePalette.stopped)
        }
        if store.sending == .underway {
          ProgressView().accessibilityLabel("Sending")
        } else {
          Button("Send to RHOBEAR") { store.send(.sendTapped) }
            .disabled(!store.canSend)
            .accessibilityIdentifier("answer-vote-send")
        }
      } footer: {
        Text("Your thumb on \(model.name) goes to RHOBEAR with your account. Send adds what you wrote, and the answer only if you switch it on.")
      }
    }
  }
}
