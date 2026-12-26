import ComposableArchitecture
import SwiftTerm
import SwiftUI
import Synchronization

/// The shell itself: the library's terminal on the whole screen, black, with its own row of keys.
/// A swipe sideways goes to the next one, a swipe from the left edge back to the list.
struct ShellView: View {
  let onSwipe: (Int) -> Void
  let onClose: () -> Void
  @State private var connection: TerminalConnection
  @Shared(.appStorage("terminal-swipes-shown")) private var wereSwipesShown = false
  @State private var showsSwipes = false

  init(server: OpenCodeServer, id: String, onSwipe: @escaping (Int) -> Void, onClose: @escaping () -> Void) {
    self.onSwipe = onSwipe
    self.onClose = onClose
    _connection = State(initialValue: TerminalConnection(server: server, id: id))
  }

  var body: some View {
    ShellScreen(connection: connection, onSwipe: onSwipe, onClose: onClose)
      .overlay(alignment: .bottom) { lineWords }
      .background(.black)
      .environment(\.colorScheme, .dark)
      .statusBarHidden(false)
      .preferredColorScheme(.dark)
      .accessibilityAction(.escape, onClose)
      .task { await connection.run() }
      .task {
        guard !wereSwipesShown else { return }
        $wereSwipesShown.withLock { $0 = true }
        showsSwipes = true
        // motion-allow: sleep-visual-timer -- long enough to read one line
        try? await Task.sleep(for: .seconds(6))
        showsSwipes = false
      }
  }

  /// Nothing while the line is up, except how to get out of here, once.
  @ViewBuilder
  private var lineWords: some View {
    if let words = connection.line.words ?? (showsSwipes ? "Swipe from the left edge to go back, across to see the next terminal." : nil) {
      HStack(spacing: 16) {
        Text(words)
          .font(.subheadline)
          .frame(maxWidth: .infinity, alignment: .leading)
        if connection.line.isOver {
          Button("Close", action: onClose)
            .openCodeTapTarget()
        }
      }
      .foregroundStyle(.white)
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(Color(white: 0.11))
    }
  }
}

extension TerminalConnection.Line {
  /// Nil while it is up.
  var words: String? {
    switch self {
    case .open: nil
    case .connecting: "Connecting…"
    case .broken: "Connection lost. Trying again; what you type is sent when it’s back."
    case .over(.ended, _): "The program has ended."
    case .over(.gone, _): "This terminal is gone."
    case .over(.notAllowed, _): TerminalsFeature.Reach.notAllowed.words
    case .over(.unsupported, _): TerminalsFeature.Reach.unsupported.words
    case .over(.signedOut, _): TerminalsFeature.Reach.signInFailed.words
    }
  }
}

private struct ShellScreen: UIViewRepresentable {
  let connection: TerminalConnection
  let onSwipe: (Int) -> Void
  let onClose: () -> Void

  func makeCoordinator() -> ShellCoordinator { ShellCoordinator(connection: connection) }

  func makeUIView(context: Context) -> ShellTerminalView {
    let view = ShellTerminalView(frame: .zero, font: .monospacedSystemFont(ofSize: ShellCoordinator.letterSize, weight: .regular))
    view.nativeBackgroundColor = .black
    view.nativeForegroundColor = UIColor(white: 0.9, alpha: 1)
    view.keyboardAppearance = .dark
    view.keyboardDismissMode = .interactive
    view.accessibilityIdentifier = "terminal"
    context.coordinator.attach(view)
    return view
  }

  func updateUIView(_ view: ShellTerminalView, context: Context) {
    context.coordinator.onSwipe = onSwipe
    context.coordinator.onClose = onClose
  }
}

final class ShellTerminalView: TerminalView {
  private nonisolated let isSilent = Mutex(false)

  nonisolated deinit {}

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { _ = becomeFirstResponder() }
  }

  /// The terminal's own answers to a program, not the person's keys. A question seen before was answered when it was asked.
  override nonisolated func send(source: SwiftTerm.Terminal, data: ArraySlice<UInt8>) {
    guard !isSilent.withLock({ $0 }) else { return }
    super.send(source: source, data: data)
  }

  func feed(_ data: Data, isOld: Bool) {
    // Read through before feed returns, so its answers are asked for within.
    isSilent.withLock { $0 = isOld }
    feed(byteArray: [UInt8](data)[...])
    isSilent.withLock { $0 = false }
  }
}

final class ShellCoordinator: NSObject, TerminalViewDelegate, TerminalConnection.Screen, UIGestureRecognizerDelegate {
  var onSwipe: (Int) -> Void = { _ in }
  var onClose: () -> Void = {}
  private let connection: TerminalConnection
  private weak var view: ShellTerminalView?
  private var shown: TerminalSize?
  /// The size comes from the computer, so it isn't told back.
  private var isTakingSize = false
  private var pinchedFrom: CGFloat = 0

  @Shared(.terminalLetterSize) private static var savedLetterSize
  static var letterSize: CGFloat { savedLetterSize }
  private static let letterSizes: ClosedRange<CGFloat> = 6...32

  init(connection: TerminalConnection) {
    self.connection = connection
  }

  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  func attach(_ view: ShellTerminalView) {
    self.view = view
    view.terminalDelegate = self
    connection.screen = self
    let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped))
    edge.edges = .left
    edge.delegate = self
    view.addGestureRecognizer(edge)
    for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
      let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
      swipe.direction = direction
      swipe.delegate = self
      swipe.require(toFail: edge)
      view.addGestureRecognizer(swipe)
    }
    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
    pinch.delegate = self
    view.addGestureRecognizer(pinch)
  }

  func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

  @objc private func edgeSwiped(_ gesture: UIGestureRecognizer) {
    guard gesture.state == .began else { return }
    view?.resignFirstResponder()
    onClose()
  }

  @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
    guard view?.hasActiveSelection != true else { return }
    onSwipe(gesture.direction == .left ? 1 : -1)
  }

  @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
    guard let view else { return }
    switch gesture.state {
    case .began: pinchedFrom = view.font.pointSize
    case .changed:
      let size = min(max((pinchedFrom * gesture.scale).rounded(), Self.letterSizes.lowerBound), Self.letterSizes.upperBound)
      if size != view.font.pointSize { view.font = .monospacedSystemFont(ofSize: size, weight: .regular) }
    case .ended: Self.$savedLetterSize.withLock { $0 = view.font.pointSize }
    default: break
    }
  }

  // MARK: The line to the computer

  func write(_ data: Data, isOld: Bool) { view?.feed(data, isOld: isOld) }

  func replace(_ data: Data, size: TerminalSize) {
    guard let view else { return }
    if size != shown {
      isTakingSize = true
      view.resize(cols: size.cols, rows: size.rows)
      isTakingSize = false
    }
    view.feed(Data("\u{1B}c".utf8) + data, isOld: true)
  }

  // MARK: The library

  func sizeChanged(source _: TerminalView, newCols: Int, newRows: Int) {
    guard newCols > 0, newRows > 0 else { return }
    let size = TerminalSize(cols: newCols, rows: newRows)
    shown = size
    if !isTakingSize { connection.resize(size) }
  }

  func send(source _: TerminalView, data: ArraySlice<UInt8>) { connection.type(Data(data)) }

  func requestOpenLink(source _: TerminalView, request: TerminalLinkRequest) {
    guard let url = URL(string: request.link), ["https", "http"].contains(url.scheme?.lowercased()) else { return }
    UIApplication.shared.open(url)
  }

  func clipboardCopy(source _: TerminalView, content: Data) {
    guard let text = String(data: content, encoding: .utf8) else { return }
    UIPasteboard.general.string = text
  }

  func setTerminalTitle(source _: TerminalView, title _: String) {}
  func hostCurrentDirectoryUpdate(source _: TerminalView, directory _: String?) {}
  func scrolled(source _: TerminalView, position _: Double) {}
  func rangeChanged(source _: TerminalView, startY _: Int, endY _: Int) {}
}

extension SharedKey where Self == AppStorageKey<Double>.Default {
  /// How large the letters in a terminal are; a pinch sets it.
  static var terminalLetterSize: Self { Self[.appStorage("terminal-letter-size"), default: 12] }
}
