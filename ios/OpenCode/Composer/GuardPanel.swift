import SwiftUI

/// The words of a big thing an agent waits for: the command, then where, why
/// and whether it can be undone; and where a lasting yes would hold.
struct GuardDetails: View {
  let question: GuardQuestion
  let input: OpenCodeJSONValue?
  let agent: String
  @Binding var pick: GuardPick

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label {
        Text(verbatim: GuardWords.title(agent: agent, question))
          .font(.body.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: GuardWords.symbol(question.first.kind)).foregroundStyle(.secondary)
      }
      .accessibilityIdentifier("guard-title")
      if pick.isChoosingAlways {
        always
      } else {
        if let command = question.command {
          Text(verbatim: command)
            .font(TranscriptMetrics.codeFont)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
        }
        rows
      }
      if question.server != nil { level }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, RequestDockView.edge)
    .padding(.bottom, 8)
  }

  private var rows: some View {
    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
      ForEach(GuardWords.rows(question, input: input)) { row in
        GridRow {
          Text(row.name).foregroundStyle(.secondary)
          Text(verbatim: row.text)
            .foregroundStyle(row.warns ? AnyShapeStyle(ThemePalette.stopped) : AnyShapeStyle(.primary))
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
      }
    }
    .font(.subheadline)
  }

  private var always: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Allowed from now on: \(Text(verbatim: GuardWords.allows(question, level: pick.level(for: question))).bold()). Take it back in Settings, What May It Do.")
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("guard-allows")
      ForEach(pick.scopes(for: question), id: \.self) { scope in
        let words = GuardWords.scope(scope, question)
        let isPicked = pick.scope(for: question) == scope
        Button { pick.scope = scope } label: {
          HStack(spacing: 10) {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
              .foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
              .accessibilityHidden(true)
            Text(words.title)
            if let detail = words.detail {
              Text(verbatim: detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
          }
          .font(.subheadline)
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("guard-scope-\(scope.rawValue)")
      }
    }
  }

  private var level: some View {
    VStack(alignment: .leading, spacing: 6) {
      Picker("What it may do there", selection: Binding(
        get: { pick.level(for: question) },
        set: { pick = GuardPick(level: $0) }
      )) {
        Text("Look Only").tag(GuardLevel.look)
        Text("May Change Things").tag(GuardLevel.change)
      }
      .pickerStyle(.segmented)
      Text(verbatim: GuardWords.levelText(pick.level(for: question), agent: agent, question))
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// What the person has picked on the card and not sent yet.
nonisolated struct GuardPick: Equatable, Sendable {
  var isChoosingAlways = false
  var scope: GuardScope?
  var level: GuardLevel?

  func level(for question: GuardQuestion) -> GuardLevel { level ?? question.askedLevel }
  func scopes(for question: GuardQuestion) -> [GuardScope] { question.scopes(level: level(for: question)) }
  func scope(for question: GuardQuestion) -> GuardScope? { scope ?? scopes(for: question).first }

  /// The level goes along only where another computer is asked about.
  func answer(_ scope: GuardScope?, for question: GuardQuestion) -> GuardAnswer {
    GuardAnswer(scope: scope, level: question.server == nil ? nil : level(for: question))
  }
}

/// How far a yes may reach. A computer that lets in only single chats takes
/// one for this chat at most, and none for good.
nonisolated enum YesReach: Equatable, Sendable {
  case once, chat, always

  init(onlyChats: Bool, save: [String]?) {
    self = !onlyChats ? .always : (save ?? []).isEmpty ? .chat : .once
  }
}

/// Yes, Once; Yes, in This Chat; Always; No.
struct GuardButtons: View {
  let question: GuardQuestion
  let reach: YesReach
  @Binding var pick: GuardPick
  /// The answer on its way, so only its button shows progress.
  let sending: Sent?
  let onAllow: (OpenCodePermissionReply, GuardAnswer, Sent) -> Void
  let onNo: () -> Void

  enum Sent: Hashable { case once, chat, always, no }

  var body: some View {
    if pick.isChoosingAlways, reach == .always {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { choosing }
        VStack(spacing: 8) { choosing }
      }
    } else if question.isAdding {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { no; once("Yes, Add It") }
        VStack(spacing: 8) { once("Yes, Add It"); no }
      }
    } else {
      ViewThatFits(in: .horizontal) {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
          GridRow { once("Yes, Once"); if reach != .once { chat } else { no } }
          if reach == .always { GridRow { always; no } } else if reach == .chat { GridRow { no.gridCellColumns(2) } }
        }
        VStack(spacing: 8) { once("Yes, Once"); if reach != .once { chat }; if reach == .always { always }; no }
      }
    }
  }

  private func once(_ title: LocalizedStringKey) -> some View {
    Button { onAllow(.once, pick.answer(nil, for: question), .once) } label: { label(title, .once) }
      .requestPermissionButtonShape()
      .openCodePrimaryButton()
      .accessibilityIdentifier("guard-once")
  }

  private var chat: some View {
    Button { onAllow(.always, pick.answer(.chat, for: question), .chat) } label: { label("Yes, in This Chat", .chat) }
      .requestPermissionButtonShape()
      .openCodeSecondaryButton()
      .accessibilityIdentifier("guard-chat")
  }

  private var always: some View {
    let mayAlways = !pick.scopes(for: question).isEmpty
    return Button { pick.isChoosingAlways = true } label: { label(mayAlways ? "Always…" : "Asked Each Time", nil) }
      .requestPermissionButtonShape()
      .openCodeSecondaryButton()
      .disabled(!mayAlways)
      .accessibilityIdentifier("guard-always")
  }

  private var no: some View {
    Button(action: onNo) { label("No", .no) }
      .requestPermissionButtonShape()
      .openCodeSecondaryButton()
      .accessibilityHint("Sends what stands in the message field as what to do instead")
      .accessibilityIdentifier("guard-no")
  }

  @ViewBuilder private var choosing: some View {
    Button { pick.isChoosingAlways = false } label: { label("Back", nil) }
      .requestPermissionButtonShape()
      .openCodeSecondaryButton()
      .accessibilityIdentifier("guard-back")
    Button {
      guard let scope = pick.scope(for: question) else { return }
      onAllow(.always, pick.answer(scope, for: question), .always)
    } label: { label("Always Allow", .always) }
      .requestPermissionButtonShape()
      .openCodePrimaryButton()
      .accessibilityIdentifier("guard-always-confirm")
  }

  private func label(_ title: LocalizedStringKey, _ kind: Sent?) -> some View {
    ZStack {
      Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).opacity(kind != nil && sending == kind ? 0 : 1)
      if let kind, sending == kind { ProgressView().accessibilityLabel("Sending") }
    }
    .frame(maxWidth: .infinity, minHeight: RequestTunables.labelHeight.value)
  }
}
