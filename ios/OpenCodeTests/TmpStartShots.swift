import ComposableArchitecture
import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Temporary, never merged: the first start, photographed.
@MainActor
struct TmpStartShots {
  private func shot(_ name: String, dark: Bool = false, large: Bool = false, _ view: some View) async throws {
    guard let folder = ProcessInfo.processInfo.environment["STORE_SHOTS"] else { return }
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    window.traitOverrides.appTheme = .openrho
    window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(large ? .accessibility1 : .large))
    window.overrideUserInterfaceStyle = dark ? .dark : .light
    window.makeKeyAndVisible()
    try await Task.sleep(for: .seconds(4))
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("start-\(name).png"))
    window.isHidden = true
  }

  private func store(_ change: (inout StartFeature.State) -> Void) -> StoreOf<StartFeature> {
    var state = StartFeature.State()
    change(&state)
    return Store(initialState: state) { StartFeature() }
  }

  private func page(_ page: StartFeature.Page, _ change: (inout StartFeature.State) -> Void = { _ in }) -> some View {
    StartView(store: store { $0.page = page; change(&$0) }, catalog: .bundled, isSignedIn: false) { Text("sign in") } computers: { EmptyView() }
  }

  @Test func shots() async throws {
    let app = Store(initialState: AppFeature.State()) { EmptyReducer<AppFeature.State, AppFeature.Action>() }
    try await shot("00-open", ResonanceView(store: app))
    try await shot("00-open-dark", dark: true, ResonanceView(store: app))
    let names: [(StartFeature.Scene, String)] = [
      (.job, "02-job"), (.tools, "03-picture"), (.models, "08-models"), (.keep, "10-stay"), (.hands, "12-hands"), (.server, "14-home"),
    ]
    for (scene, name) in names { try await shot(name, page(.show) { $0.scene = scene }) }
    try await shot("05-search", page(.show) { $0.scene = .tools; $0.tool = "search" })
    try await shot("06-voice", page(.show) { $0.scene = .tools; $0.tool = "voice" })
    try await shot("12-hands-dark", dark: true, page(.show) { $0.scene = .hands })
    try await shot("08-models-large", large: true, page(.show) { $0.scene = .models })
    try await shot("15-start", page(.choose))
    try await shot("17-connect", page(.connect))
    try await shot("18-link", page(.link))
    try await shot("29-look", LookAroundView(store: store { _ in }, catalog: .bundled, hasComputer: false))
    try await shot("shelf-imagine", LookAroundView(store: store { $0.shelf = "imagine" }, catalog: .bundled, hasComputer: false))
    try await shot("kind-works", LookAroundView(store: store { $0.kind = .works }, catalog: .bundled, hasComputer: false))
    try await shot("25-you", YouView(store: store { _ in }, catalog: .bundled, person: nil, computers: 1))
    try await shot("about", YouView(store: store { $0.isAboutOpen = true }, catalog: .bundled, person: nil, computers: 1))
  }

  @Test func voice() async throws {
    @Shared(.voiceEngine) var engine
    @Shared(.voiceTurns) var turns
    @Shared(.voiceModeEnabled) var isOn
    $isOn.withLock { $0 = true }
    defer { $engine.withLock { $0 = .gptLive }; $turns.withLock { $0 = VoiceTurns() }; $isOn.withLock { $0 = false } }
    for part in VoicePart.allCases { try await shot("voice-\(part)", NavigationStack { VoiceSettingsView(part: part) }) }
    $engine.withLock { $0 = .realtime }
    try await shot("voice-smart", NavigationStack { VoiceSettingsView(part: .turns) })
    $turns.withLock { $0 = VoiceTurns(mode: .simple, pause: 900) }
    try await shot("voice-simple", NavigationStack { VoiceSettingsView(part: .turns) })
    try await shot("voice-dark", dark: true, NavigationStack { VoiceSettingsView(part: .turns) })
    try await shot("voice-large", large: true, NavigationStack { VoiceSettingsView(part: .thinks) })
  }
}
