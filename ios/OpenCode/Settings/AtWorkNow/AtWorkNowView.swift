import ComposableArchitecture
import SwiftUI

/// Settings › At Work Now: a block for every saved computer, the one in use
/// first, with how it is doing and the chats its agents run now. A tap opens
/// a chat, switching computers first when it lives on another one.
struct AtWorkNowView: View {
  @State private var store: StoreOf<AtWorkNowFeature>
  private let onOpenSession: (OpenCodeServer, String) -> Void
  @Environment(\.scenePhase) private var scenePhase

  init(
    current: OpenCodeServer?,
    saved: [OpenCodeServer],
    onOpenSession: @escaping (OpenCodeServer, String) -> Void
  ) {
    _store = State(initialValue: Store(
      initialState: AtWorkNowFeature.State(current: current, saved: saved)
    ) {
      AtWorkNowFeature()
    })
    self.onOpenSession = onOpenSession
  }

  var body: some View {
    List {
      if store.isLoading {
        Section {
          ProgressView()
            .frame(maxWidth: .infinity, minHeight: 240)
            .listRowBackground(Color.clear)
        }
      } else if store.computers.isEmpty {
        Section {
          Text("Add a computer to see its agents.")
            .foregroundStyle(.secondary)
        }
      } else {
        ForEach(store.computers) { computer in
          computerSection(computer)
        }
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle("At Work Now")
    .screenName("Settings › At Work Now")
    .navigationBarTitleDisplayMode(.inline)
    .accessibilityIdentifier("at-work-now")
    .task {
      store.send(.sceneChanged(scenePhase == .active))
      store.send(.task)
    }
    .onDisappear { store.send(.disappeared) }
    .onChange(of: scenePhase) { _, phase in
      store.send(.sceneChanged(phase == .active))
    }
    .onChange(of: store.openRequest) { _, request in
      guard let request else { return }
      store.send(.openHandled)
      onOpenSession(request.server, request.sessionID)
    }
  }

  @ViewBuilder
  private func computerSection(_ computer: AtWorkNowFeature.Computer) -> some View {
    Section {
      header(computer)

      if let health = computer.health {
        processorLine(health.cpu)
          .opacity(computer.lastAskFailed ? 0.55 : 1)
        memoryLine(health.memory)
          .opacity(computer.lastAskFailed ? 0.55 : 1)
        diskLine(health.disk)
          .opacity(computer.lastAskFailed ? 0.55 : 1)
      } else if AtWorkNowFeature.showsUpdateLine(computer) {
        Text("Update OpenRho on this computer to see this")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      ForEach(computer.chats) { chat in
        chatRow(computer, chat)
          .opacity(computer.lastAskFailed ? 0.55 : 1)
      }

      if let lastSeen = computer.lastSeen, computer.lastAskFailed {
        Text("Last seen \(AtWorkNowFeature.relativeWords(since: lastSeen, now: Date()))")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func header(_ computer: AtWorkNowFeature.Computer) -> some View {
    HStack(spacing: 8) {
      Text(computer.name)
        .font(.headline)
        .lineLimit(1)
      Spacer(minLength: 8)
      Text(computer.reach.words)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(stateColor(computer.reach))
        .multilineTextAlignment(.trailing)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(computer.name)
    .accessibilityValue(computer.reach.words)
  }

  private func processorLine(_ cpu: OpenCodeServerHealth.CPU?) -> some View {
    let busy = cpu?.busy.map { min(1, max(0, $0)) }
    return healthLine(
      title: "Processor",
      fraction: busy,
      words: busy.map { AtWorkNowFeature.percentWords($0) } ?? "Checking…",
      low: false
    )
  }

  private func memoryLine(_ space: OpenCodeServerHealth.Space?) -> some View {
    let words = AtWorkNowFeature.spaceWords(space, memory: true)
    return healthLine(title: "Memory", fraction: AtWorkNowFeature.freeFraction(space), words: words.text, low: words.isLow)
  }

  private func diskLine(_ space: OpenCodeServerHealth.Space?) -> some View {
    let words = AtWorkNowFeature.spaceWords(space)
    return healthLine(title: "Disk", fraction: AtWorkNowFeature.freeFraction(space), words: words.text, low: words.isLow)
  }

  private func healthLine(title: String, fraction: Double?, words: String, low: Bool) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 10) {
        Text(title)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .frame(minWidth: 62, alignment: .leading)
        bar(fraction, low: low)
        value(words, low: low)
          .fixedSize()
      }
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(title)
            .font(.footnote)
            .foregroundStyle(.secondary)
          Spacer(minLength: 6)
          value(words, low: low)
        }
        bar(fraction, low: low)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(Self.healthValue(words, low: low))
  }

  private func value(_ words: String, low: Bool) -> some View {
    HStack(spacing: 6) {
      Text(words)
        .font(.footnote)
        .foregroundStyle(.secondary)
      if low {
        Text("Low")
          .font(.caption.weight(.semibold))
          .foregroundStyle(stateColor(.signInFailed))
      }
    }
  }

  private func bar(_ fraction: Double?, low: Bool) -> some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule().fill(Color.primary.opacity(0.12))
        if let fraction {
          Capsule()
            .fill(low ? stateColor(.signInFailed) : Color.accentColor)
            .frame(width: CGFloat(max(0, min(1, fraction))) * proxy.size.width)
        }
      }
    }
    .frame(height: 3)
    .frame(minWidth: 44)
    .accessibilityHidden(true)
  }

  private func chatRow(_ computer: AtWorkNowFeature.Computer, _ chat: AtWorkNowFeature.Chat) -> some View {
    Button {
      store.send(.chatTapped(serverID: computer.id, sessionID: chat.id))
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(chat.title ?? "Untitled session")
            .foregroundStyle(.primary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
          if let folder = chat.folder {
            Text(folder)
              .font(.footnote)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 8)
        if chat.helpers > 0 {
          Text(chat.helpers == 1 ? "and 1 helper" : "and \(chat.helpers) helpers")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize()
        }
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(chat.title ?? "Untitled session")
    .accessibilityValue(Self.chatValue(chat))
    .accessibilityHint("Opens this session")
  }

  private func stateColor(_ reach: AtWorkNowFeature.Reach) -> Color {
    switch reach {
    case .atWork: ThemePalette.done
    case .quiet: .gray
    case .off: ThemePalette.stopped
    case .signInFailed: ThemePalette.waiting
    case .waiting: .gray
    }
  }

  static func chatValue(_ chat: AtWorkNowFeature.Chat) -> String {
    var parts: [String] = []
    if let folder = chat.folder { parts.append(folder) }
    if chat.helpers == 1 { parts.append("and 1 helper") }
    if chat.helpers > 1 { parts.append("and \(chat.helpers) helpers") }
    return parts.joined(separator: ", ")
  }

  static func healthValue(_ words: String, low: Bool) -> String {
    low ? "\(words), Low" : words
  }
}
