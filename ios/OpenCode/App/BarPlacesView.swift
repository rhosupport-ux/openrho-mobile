import ComposableArchitecture
import SwiftUI

/// The side menu's button, on every page of the bar.
struct BarMenuButton: View {
  let onTap: () -> Void

  var body: some View {
    Button(action: onTap) {
      Image(systemName: "line.3.horizontal")
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(ThemePalette.strongText)
        .frame(width: 44, height: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Open chats")
  }
}

/// The greeting over the board, one or two real things that wait, and the message box.
struct BarHomeView: View {
  let home: StoreOf<HomeFeature>
  let start: StoreOf<StartFeature>
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let waiting = BarRow.waiting(home.state.barRows(nil))
    VStack(spacing: 0) {
      HStack {
        BarMenuButton { start.send(.asked(.menu)) }
        Spacer()
        Button { start.send(.modePicked(colorScheme == .dark ? .light : .dark)) } label: {
          Image(systemName: colorScheme == .dark ? "sun.max" : "moon")
            .font(.system(size: 19))
            .foregroundStyle(ThemePalette.strongText)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(colorScheme == .dark ? "Light look" : "Dark look")
      }
      .padding(.horizontal, 8)
      Spacer(minLength: 12)
      VStack(spacing: 6) {
        Text(Self.greeting(hour: Calendar.current.component(.hour, from: .now)))
          .font(.largeTitle.weight(.bold))
          .foregroundStyle(ThemePalette.strongText)
          .accessibilityAddTraits(.isHeader)
        Text("What should we build?")
          .font(.title3)
          .foregroundStyle(ThemePalette.secondaryText)
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, 20)
      Spacer(minLength: 12)
      VStack(spacing: 8) {
        ForEach(waiting) { row in
          BarRowView(row: row) { start.send(.asked(.session(row.id))) }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 8)
      BarAskBox(prompt: "Ask Rho anything", onTalk: home.state.drawerShowsCallButton ? { start.send(.asked(.talk)) } : nil) {
        start.send(.asked(.newChat(.chat)))
      }
    }
    .frame(maxWidth: 700)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background { BarBackdrop() }
    .screenName("Home")
  }

  nonisolated static func greeting(hour: Int) -> String {
    switch hour {
    case 5..<12: "Good morning."
    case 12..<18: "Good afternoon."
    default: "Good evening."
    }
  }
}

/// A page of chats: its name, its sections, and its message box.
private struct BarPage<Head: View>: View {
  struct Part: Identifiable {
    var id: String
    var rows: [BarRow]
  }

  let title: String
  let note: String?
  let parts: [Part]
  let empty: String
  let prompt: String
  let start: StoreOf<StartFeature>
  let side: ChatSide
  @ViewBuilder let head: Head

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        BarMenuButton { start.send(.asked(.menu)) }
        VStack(alignment: .leading, spacing: 0) {
          Text(title)
            .font(.title2.weight(.bold))
            .foregroundStyle(ThemePalette.strongText)
            .accessibilityAddTraits(.isHeader)
          if let note {
            Text(note).font(.footnote).foregroundStyle(ThemePalette.secondaryText)
          }
        }
        Spacer()
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 8) {
          head
          if parts.allSatisfy(\.rows.isEmpty) {
            Text(empty)
              .font(.subheadline)
              .foregroundStyle(ThemePalette.secondaryText)
              .frame(maxWidth: .infinity)
              .padding(.top, 40)
          }
          ForEach(parts.filter { !$0.rows.isEmpty }) { part in
            Text(part.id)
              .font(.footnote.weight(.semibold))
              .foregroundStyle(ThemePalette.secondaryText)
              .padding(.top, 10)
              .accessibilityAddTraits(.isHeader)
            ForEach(part.rows) { row in
              BarRowView(row: row) { start.send(.asked(.session(row.id))) }
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
      }
      BarAskBox(prompt: prompt) { start.send(.asked(.newChat(side))) }
    }
    .frame(maxWidth: 700)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ThemePalette.canvas)
  }
}

/// The plain chats: pinned first, then by day.
struct BarChatView: View {
  let home: StoreOf<HomeFeature>
  let start: StoreOf<StartFeature>

  var body: some View {
    let rows = home.state.barRows(.chat)
    let rest = rows.filter { !$0.isPinned }
    let calendar = Calendar.current
    BarPage(
      title: "Chat", note: nil,
      parts: [
        .init(id: "Pinned", rows: rows.filter(\.isPinned)),
        .init(id: "Today", rows: rest.filter { calendar.isDateInToday($0.updatedAt) }),
        .init(id: "Yesterday", rows: rest.filter { calendar.isDateInYesterday($0.updatedAt) }),
        .init(id: "Earlier", rows: rest.filter { !calendar.isDateInToday($0.updatedAt) && !calendar.isDateInYesterday($0.updatedAt) }),
      ],
      empty: "No chats yet.", prompt: "Ask anything", start: start, side: .chat
    ) { EmptyView() }
    .screenName("Chat")
  }
}

/// What builds things: the terminals and servers, then what needs you, what works and what is done.
struct BarCodeView: View {
  let home: StoreOf<HomeFeature>
  let start: StoreOf<StartFeature>
  @State private var project: String?
  @Shared(.terminalsDoor) private var door

  var body: some View {
    let all = home.state.barRows(.code)
    let projects = Array(Set(all.compactMap(\.project))).sorted()
    let chosen = project.flatMap { projects.contains($0) ? $0 : nil }
    let rows = all.filter { chosen == nil || $0.project == chosen }
    BarPage(
      title: "Code",
      note: home.state.isConnected ? "\(home.state.server.friendlyName) is connected" : nil,
      parts: [
        .init(id: "Needs you", rows: rows.filter { $0.kind == .needsYou }),
        .init(id: "Working", rows: rows.filter { $0.kind == .working }),
        .init(id: "Done", rows: rows.filter { $0.kind == .new || $0.kind == .quiet }),
      ],
      empty: "Nothing built yet.", prompt: "Say what to build", start: start, side: .code
    ) {
      HStack(spacing: 8) {
        if !home.state.onlyChats {
          tile("Terminals", sign: "p-running") { $door.withLock { $0 = TerminalsDoor() } }
        }
        tile("Servers", sign: "p-servers") { start.send(.asked(.computers)) }
      }
      if projects.count > 1 {
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            chip("All", isChosen: chosen == nil) { project = nil }
            ForEach(projects, id: \.self) { name in chip(name, isChosen: chosen == name) { project = name } }
          }
        }
        .scrollIndicators(.hidden)
      }
    }
    .screenName("Code")
  }

  private func tile(_ name: String, sign: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        BarSign(name: sign)
        Text(name).font(.footnote.weight(.semibold))
      }
      .foregroundStyle(ThemePalette.strongText)
      .frame(maxWidth: .infinity, minHeight: 68)
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(ThemePalette.border, lineWidth: 0.5))
      .contentShape(.rect(cornerRadius: 16))
    }
    .buttonStyle(.plain)
  }

  private func chip(_ name: String, isChosen: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(name)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(isChosen ? ThemePalette.sendButtonForeground : ThemePalette.strongText)
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .background(isChosen ? ThemePalette.sendButtonBackground : ThemePalette.canvas, in: .capsule)
        .overlay(Capsule().strokeBorder(ThemePalette.border, lineWidth: isChosen ? 0 : 0.5))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }
}

/// Rho: what needs you and what works, across every chat.
struct BarRhoView: View {
  let home: StoreOf<HomeFeature>
  let start: StoreOf<StartFeature>

  var body: some View {
    let rows = home.state.barRows(nil)
    let needs = rows.filter { $0.kind == .needsYou }
    let working = rows.filter { $0.kind == .working }
    BarPage(
      title: "Rho",
      note: "\(needs.count) need you, \(working.count) working",
      parts: [
        .init(id: "Needs you", rows: needs),
        .init(id: "Working", rows: working),
        .init(id: "New", rows: rows.filter { $0.kind == .new }),
      ],
      empty: "Nothing waits for you.", prompt: "Ask Rho anything", start: start, side: .chat
    ) { EmptyView() }
    .screenName("Rho")
  }
}
