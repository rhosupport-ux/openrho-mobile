import ComposableArchitecture
import SwiftUI

/// The person's own terminals over everything. Android: TerminalsView.kt.
struct TerminalsView: View {
  @State private var store: StoreOf<TerminalsFeature>
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  @Shared(.terminalsDoor) private var door
  @State private var addsMachine = false
  private let onClose: () -> Void

  init(current: OpenCodeServer?, saved: [OpenCodeServer], onClose: @escaping () -> Void) {
    @Shared(.ownMachines) var machines
    let state = TerminalsFeature.State(current: current, saved: saved, machines: machines)
    _store = State(initialValue: Store(initialState: state) { TerminalsFeature() })
    self.onClose = onClose
  }

  var body: some View {
    ZStack {
      NavigationStack {
        page
          .navigationTitle("Terminals")
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Close", systemImage: "xmark", action: onClose)
            }
          }
      }
      .accessibilityHidden(store.shell != nil)
      if let shell = store.shell, let id = shell.terminal.id {
        ShellView(server: shell.server, id: id, onSwipe: { store.send(.swiped($0)) }, onClose: { store.send(.shellClosed) })
          .id(shell.id + id)
          .transition(.move(edge: .trailing))
      }
    }
    .animation(Motion.swap.animation(reduceMotion: reducedMotion), value: store.shell == nil)
    .screenName("Terminals")
    .task { store.send(.task) }
    .onChange(of: door?.wanted, initial: true) { _, wanted in
      guard let wanted else { return }
      store.send(.wantedFromOutside(wanted))
      $door.withLock { $0?.wanted = nil }
    }
    .onDisappear { store.send(.disappeared) }
    // The lock's own sheet makes the app inactive, never background.
    .onChange(of: scenePhase) { _, phase in store.send(.sceneChanged(isActive: phase != .background)) }
  }

  @ViewBuilder
  private var page: some View {
    if store.lock != .open {
      locked
    } else {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          if let trouble = store.trouble {
            Text(trouble)
              .foregroundStyle(ThemePalette.stopped)
              .onTapGesture { store.send(.troubleSeen) }
          }
          if store.computers.isEmpty {
            Text("No computer is connected for terminals yet. Pair one with OpenRho, or add one you reach by ssh.")
              .foregroundStyle(ThemePalette.secondaryText)
          }
          ForEach(store.computers) { computer($0) }
          Button("Add a Computer by ssh", systemImage: "plus") { addsMachine = true }
            .openCodeTapTarget()
            .padding(.top, 12)
            .accessibilityIdentifier("terminals-add-machine")
          Toggle("Ask for Face ID or Passcode Every Hour", isOn: Binding(get: { store.asksForLock }, set: { store.send(.asksForLockChanged($0)) }))
            .padding(.top, 24)
            .accessibilityIdentifier("terminals-ask-for-lock")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
      }
      .background(ThemePalette.canvas)
      .sheet(isPresented: $addsMachine) { AddMachineView { store.send(.machineAdded($0, $1)) } }
      .accessibilityIdentifier("terminals")
    }
  }

  @ViewBuilder
  private var locked: some View {
    if store.lock != .asking {
      ContentUnavailableView {
        Label("Your Terminals Are Locked", systemImage: "lock.fill")
      } description: {
        Text(
          store.lock == .noLock
            ? "A terminal can do everything on your computer. Set a passcode on this iPhone first, then come back."
            : "A terminal can do everything you can do on that computer."
        )
      } actions: {
        Button("Unlock") { store.send(.unlockTapped) }
          .openCodePrimaryButton()
      }
    }
  }

  @ViewBuilder
  private func computer(_ computer: TerminalsFeature.Computer) -> some View {
    HStack {
      Text(computer.server.friendlyName)
        .font(.headline)
        .lineLimit(1)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 8)
      if store.opening == computer.id {
        ProgressView()
      } else if computer.reach == .here {
        Button("New Terminal", systemImage: "plus") { store.send(.newTapped(computerID: computer.id)) }
          .labelStyle(.iconOnly)
          .openCodeTapTarget()
      }
      if computer.server.isOwnMachine, !computer.isBought {
        Menu("Options", systemImage: "ellipsis") {
          Button("Remove This Computer", systemImage: "trash", role: .destructive) { store.send(.machineRemoved(computerID: computer.id)) }
        }
        .labelStyle(.iconOnly)
        .openCodeTapTarget()
      }
    }
    .frame(minHeight: 44)
    .padding(.top, 12)
    if computer.reach == .waiting || computer.reach == .lettingIn { ProgressView() }
    if computer.reach.waitsForPerson {
      MachineAtTheDoor(computer: computer) { store.send($0) }
    } else if let words = computer.words {
      Text(words)
        .foregroundStyle(ThemePalette.secondaryText)
    }
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
      ForEach(computer.terminals.map { TerminalsFeature.Tile(server: computer.server, terminal: $0) }) { tile in
        TerminalTile(terminal: tile.terminal, isOpening: store.opening == tile.id, isOld: computer.reach != .here) {
          store.send(.tileTapped(tile.id))
        }
      }
    }
  }
}

private extension TerminalsFeature.Computer {
  var words: String? {
    if let words = reach.words { return words }
    guard reach == .here else { return nil }
    if server.isOwnMachine, !hasTmux {
      return
        "tmux isn’t installed here. You can open a terminal, but it ends when your iPhone sleeps or loses the connection. With tmux it keeps running."
    }
    return terminals.isEmpty ? "Nothing is open on this computer." : nil
  }
}

/// What it is called, how it is doing, and the last lines on its screen.
private struct TerminalTile: View {
  let terminal: Terminal
  let isOpening: Bool
  /// The computer stopped answering: what stands here is how it was.
  let isOld: Bool
  let onTap: () -> Void

  private static let lines = 5

  var body: some View {
    Button(action: onTap) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text(terminal.displayName)
            .font(.headline)
            .lineLimit(1)
          Spacer(minLength: 8)
          if isOpening {
            ProgressView()
          } else if let state = terminal.state, !isOld {
            if state == .needsYou { Circle().fill(ThemePalette.waiting).frame(width: 8, height: 8) }
            Text(state.words)
              .font(.footnote)
              .foregroundStyle(state == .needsYou ? ThemePalette.text : ThemePalette.secondaryText)
          }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        Text(terminal.lastLines(Self.lines))
          .font(.system(size: 10, design: .monospaced))
          .lineLimit(Self.lines, reservesSpace: true)
          .foregroundStyle(Color(white: 0.84))
          .fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(.black)
          .clipped()
          .accessibilityHidden(true)
      }
      .background(ThemePalette.userBubble)
      .clipShape(.rect(cornerRadius: 16))
      .contentShape(.rect(cornerRadius: 16))
    }
    .buttonStyle(.plain)
    .disabled(isOld)
    .accessibilityLabel([terminal.displayName, isOld ? nil : terminal.state?.words].compactMap(\.self).joined(separator: ", "))
    .accessibilityIdentifier("terminal-tile")
  }
}

extension Terminal {
  var displayName: String {
    name ?? tmux.map { "\($0.session): \($0.window)" } ?? (title.isEmpty ? program : title)
  }

  func lastLines(_ count: Int) -> String {
    let end = lines.lastIndex { !$0.allSatisfy(\.isWhitespace) } ?? -1
    return lines.prefix(end + 1).suffix(count).joined(separator: "\n")
  }
}

extension Terminal.State {
  var words: String {
    switch self {
    case .needsYou: "Needs you"
    case .working: "Working"
    case .quiet: "Quiet"
    case .done: "Done"
    case .stopped: "Stopped"
    }
  }
}
