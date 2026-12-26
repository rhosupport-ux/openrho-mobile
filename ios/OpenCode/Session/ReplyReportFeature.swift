import ComposableArchitecture
import SwiftUI

/// Reporting one AI reply to RHOBEAR, from the reply itself and without leaving the app.
@Reducer
struct ReplyReportFeature {
  @ObservableState
  struct State: Equatable, Identifiable {
    /// The reply's transcript ID.
    let id: String
    let reply: String
    /// The model that wrote the reply, shown and sent with it; nil when it isn't known.
    let model: String?
    var reason: ReplyReport.Reason?
    var note = ""
    var isSending = false
    /// No confirmation came, so it may have arrived. Sending again is right: a second copy costs RHOBEAR less than a missed report.
    var failed = false
    /// RHOBEAR's reference, once it has the report.
    var reference: String?

    var canSend: Bool { reason != nil && !isSending && reference == nil }
  }

  enum Action: Equatable {
    case reasonPicked(ReplyReport.Reason?)
    case noteChanged(String)
    case sendTapped
    case sent(String)
    case sendFailed
  }

  @Dependency(\.rhobearAccount) private var rhobearAccount

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .reasonPicked(reason):
        if !state.isSending { state.reason = reason }
        return .none
      case let .noteChanged(note):
        if !state.isSending { state.note = ReplyReport.shortened(note, to: ReplyReport.noteLimit) }
        return .none
      case .sendTapped:
        guard state.canSend, let reason = state.reason else { return .none }
        state.isSending = true
        state.failed = false
        let report = ReplyReport(reason: reason, reply: state.reply, model: state.model, note: state.note)
        let client = rhobearAccount
        return .run { send in
          do {
            // Its own task: once sent it finishes, even if the session under the sheet changes.
            let reference = try await Task { try await client.report(report) }.value
            await send(.sent(reference))
          } catch {
            await send(.sendFailed)
          }
        }
      case let .sent(reference):
        state.isSending = false
        state.reference = reference
        return .none
      case .sendFailed:
        state.isSending = false
        state.failed = true
        return .none
      }
    }
  }
}

extension SessionFeature.State {
  /// The model that wrote `replyID`: a later switch names the one before it,
  /// otherwise it is the session's own. A model picked for the next message isn't it.
  func modelName(ofReply replyID: String) -> String? {
    writer(ofReply: replyID).map { modelName(of: $0) }
  }

  func writer(ofReply replyID: String) -> OpenCodeModelRef? {
    var before: OpenCodeModelRef?
    if let reply = items.lastIndex(where: { $0.id == replyID }) {
      for case let .modelSwitch(_, _, previous?, _) in items[(reply + 1)...] {
        before = previous
        break
      }
    }
    return before ?? session?.model ?? (pendingModel == nil ? currentModel : nil)
  }
}

/// The report's sheet over the session.
struct ReplyReportSheet: ViewModifier {
  @Bindable var store: StoreOf<SessionFeature>

  func body(content: Content) -> some View {
    content.sheet(item: $store.scope(\.replyReport, action: \.replyReport)) { ReplyReportView(store: $0) }
  }
}

/// What leaves the phone is on screen before Send: the reply (cut as it is
/// sent), the model and the person's own line.
struct ReplyReportView: View {
  @Bindable var store: StoreOf<ReplyReportFeature>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Group {
        if let reference = store.reference {
          ContentUnavailableView(
            "Report Sent", systemImage: "checkmark.circle",
            description: Text("Thank you. RHOBEAR has your report. Its reference is \(reference).")
          )
        } else {
          form
        }
      }
      .navigationTitle("Report This Reply")
      .screenName("Report Reply")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(store.reference == nil ? "Cancel" : "Done") { dismiss() }
            .disabled(store.isSending)
            .accessibilityIdentifier("reply-report-close")
        }
        if store.reference == nil {
          ToolbarItem(placement: .confirmationAction) {
            if store.isSending {
              ProgressView().accessibilityLabel("Sending the report")
            } else {
              Button("Send") { store.send(.sendTapped) }
                .disabled(!store.canSend)
                .accessibilityIdentifier("reply-report-send")
            }
          }
        }
      }
    }
    // The answer, or that none came, is always seen: 30 seconds at most.
    .interactiveDismissDisabled(store.isSending)
  }

  private var form: some View {
    Form {
      if store.failed {
        Section {
          Label("Couldn’t confirm that the report arrived. Check your connection and try again.", systemImage: "exclamationmark.triangle")
            .foregroundStyle(ThemePalette.stopped)
        }
      }
      Section("What’s Wrong with It?") {
        Picker("Reason", selection: $store.reason.sending(\.reasonPicked)) {
          ForEach(ReplyReport.Reason.allCases) { Text($0.rawValue).tag(Optional($0)) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        TextField("Add a line (optional)", text: $store.note.sending(\.noteChanged), axis: .vertical)
          .accessibilityIdentifier("reply-report-note")
      }
      Section {
        Text(ReplyReport.target).font(.footnote).foregroundStyle(.secondary)
        if let model = store.model { LabeledContent("Model", value: ReplyReport.sentModel(model)) }
        if let note = ReplyReport.sentNote(store.note) { LabeledContent("Your Line", value: note) }
        Text(ReplyReport.sentReply(store.reply))
          .font(.footnote)
          .accessibilityIdentifier("reply-report-preview")
      } header: {
        Text("What Is Sent")
      } footer: {
        Text("This goes to RHOBEAR, with the reason you pick. If the reply holds a password or a key, don’t send it. By sending it you say the report is honest and accurate.")
      }
    }
    .disabled(store.isSending)
  }
}
