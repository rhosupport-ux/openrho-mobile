import ComposableArchitecture
import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Temporary, never merged: Settings › Voice and the Talk sheet, photographed.
@MainActor
struct TmpVoiceShots {
  private func shot(_ name: String, dark: Bool = false, large: Bool = false, scroll: Bool = false, _ view: some View) async throws {
    guard let folder = ProcessInfo.processInfo.environment["STORE_SHOTS"] else { return }
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(large ? .accessibility1 : .large))
    window.overrideUserInterfaceStyle = dark ? .dark : .light
    window.makeKeyAndVisible()
    try await Task.sleep(for: .seconds(3))
    if scroll, let list = Self.scrollView(in: window) {
      list.setContentOffset(CGPoint(x: 0, y: max(0, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)), animated: false)
      try await Task.sleep(for: .seconds(1))
    }
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("voice-\(name).png"))
    window.isHidden = true
  }

  private static func scrollView(in view: UIView) -> UIScrollView? {
    if let found = view as? UIScrollView, found.contentSize.height > 200 { return found }
    return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
  }

  @Test func shots() async throws {
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret", name: "My Mac")
    let page = NavigationStack { VoiceSettingsView(server: server) }
    try await shot("page", page)
    try await shot("page-end", scroll: true, page)
    try await shot("page-dark", dark: true, page)
    try await shot("page-large", large: true, page)
    try await shot("read-aloud", NavigationStack { ListenVoicePicker() })
    let store = Store(initialState: VoiceSettingsFeature.State(server: server)) { VoiceSettingsFeature() }
    try await shot("key", NavigationStack { VoiceProviderAccountPage(store: store, send: { _ in }) })
    try await shot("talk-sheet", TalkSetupView(need: .key, onContinue: {}, onNotNow: {}))
    try await shot("consent", VoiceAIConsentSheet(provider: .openAI) { _ in })
  }
}
