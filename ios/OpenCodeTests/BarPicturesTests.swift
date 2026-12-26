import ComposableArchitecture
import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Pictures of the bar's pages with sample chats, written beside the test run for a person to look at.
@MainActor
struct BarPicturesTests {
  private let server = OpenCodeServer(url: "http://10.0.0.5:4096", username: "opencode", password: "p")

  private var home: StoreOf<HomeFeature> {
    let projects = [OpenCodeProject(id: "p", name: "Website", directory: "/Users/kit/Website")]
    let sessions = [
      OpenCodeSession(id: "a", title: "Saturday hours", projectID: "p", directory: "/Users/kit/Website", updatedAt: .now),
      OpenCodeSession(id: "b", title: "Order form", projectID: "p", directory: "/Users/kit/Website", updatedAt: .now.addingTimeInterval(-3_600)),
      OpenCodeSession(id: "c", title: "Page fits a phone", projectID: "p", directory: "/Users/kit/Website", updatedAt: .now.addingTimeInterval(-90_000)),
    ]
    let state = HomeFeature.State(server: server, snapshot: OpenCodeHomeSnapshot(projects: projects, sessions: sessions, activeSessionIDs: []))
    return Store(initialState: state) { EmptyReducer<HomeFeature.State, HomeFeature.Action>() }
  }

  private func start(_ change: (inout StartFeature.State) -> Void = { _ in }) -> StoreOf<StartFeature> {
    var state = StartFeature.State()
    state.usesBar = true
    change(&state)
    return Store(initialState: state) { EmptyReducer<StartFeature.State, StartFeature.Action>() }
  }

  private func page(_ tab: StartFeature.Tab, folder: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
    VStack(spacing: 0) {
      content()
      AppBar(tab: tab, isFolderOpen: folder, pins: []) { _ in }
    }
    .background(ThemePalette.canvas)
  }

  private func shoot(_ name: String, _ view: some View) async throws {
    let folder = URL(filePath: "/tmp/openrho-shots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    for (word, style) in [("night", UIUserInterfaceStyle.dark), ("day", .light)] {
      let window = UIWindow(windowScene: scene)
      window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
      window.windowLevel = .alert + 1
      window.overrideUserInterfaceStyle = style
      window.rootViewController = UIHostingController(rootView: view)
      window.isHidden = false
      try await Task.sleep(for: .seconds(1.5))
      let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
      try #require(picture.pngData()).write(to: folder.appending(path: "\(name)-\(word).png"))
      window.isHidden = true
    }
  }

  @Test
  func thePairingPictureIsDrawn() async throws {
    let picture = try #require(PairingPicture.named("lighthouse"))
    try await shoot("10-pairing", PairingPictureView(picture: picture) { _ in })
  }

  @Test
  func thePagesAreDrawn() async throws {
    let home = home
    try await shoot("1-home", page(.home) { BarHomeView(home: home, start: start()) })
    try await shoot("2-chat", page(.chat) { BarChatView(home: home, start: start()) })
    try await shoot("3-code", page(.code) { BarCodeView(home: home, start: start()) })
    try await shoot("4-rho", page(.rho) { BarRhoView(home: home, start: start()) })
    try await shoot("5-everything", page(.home, folder: true) { BarFolderView(start: start(), server: server, onlyChats: false) })
    let catalog = StartCatalog.bundled
    for (name, step) in [("6-first-job", StartFeature.Page.show), ("7-first-start", .choose), ("8-first-may", .may), ("9-first-say", .say)] {
      try await shoot(name, StartDrawnView(store: start { $0.page = step }, catalog: catalog).background(ThemePalette.canvas))
    }
  }
}
