import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Temporary, never merged: a model's thoughts, photographed.
@MainActor
struct TmpThoughtShots {
  private func shot(_ name: String, dark: Bool = false, large: Bool = false, _ view: some View) async throws {
    guard let folder = ProcessInfo.processInfo.environment["STORE_SHOTS"] else { return }
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    window.traitOverrides.appTheme = .openrho
    window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(large ? .accessibility1 : .large))
    window.overrideUserInterfaceStyle = dark ? .dark : .light
    window.makeKeyAndVisible()
    try await Task.sleep(for: .seconds(3))
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("thought-\(name).png"))
    window.isHidden = true
  }

  @Test func shots() async throws {
    let now = Date()
    let short = "**Reading the list**\n\nThe shop opens at nine. Bread first, then the market, because the market closes at one."
    let long = Array(repeating: short, count: 9).joined(separator: "\n\n")
    let ended = now.addingTimeInterval(-60)
    func thought(_ text: String, summary: Bool = false, live: Bool = false) -> OpenCodeThought {
      OpenCodeThought(text: text, startedAt: ended.addingTimeInterval(-43), completedAt: live ? nil : ended, isSummary: summary, isLive: live)
    }
    let live = VStack(alignment: .leading, spacing: 12) {
      ThoughtView(thought: thought(long, live: true)) { _ in }
      WorkingLineRow(activity: WorkingActivity(
        arrival: WorkingArrival(what: .thinking(LiveThought(id: "t", since: now.addingTimeInterval(-252), heard: now)), at: now, sawStart: true),
        showsThought: true, offer: ThinkingOffer(thoughtID: "t", canThinkLess: true)
      ), toggleThought: {})
      WorkingLineRow(activity: WorkingActivity(
        arrival: WorkingArrival(what: .thinking(LiveThought(id: "t", since: now.addingTimeInterval(-9), heard: now)), at: now, sawStart: true),
        showsThought: false
      ), toggleThought: {})
      Spacer()
    }.padding(.horizontal, 16).padding(.top, 70)
    let done = VStack(alignment: .leading, spacing: 16) {
      InlineToolGroupHeaderLabel(header: InlineToolGroupHeader([.thought(id: "a", thought: thought(short))]))
      ThoughtView(thought: thought(short)) { _ in }
      ThoughtView(thought: thought(short, summary: true)) { _ in }
      ThoughtView(thought: thought("")) { _ in }
      Spacer()
    }.padding(.horizontal, 16).padding(.top, 70)
    try await shot("live", live)
    try await shot("live-dark", dark: true, live)
    try await shot("live-large", large: true, live)
    try await shot("done", done)
    try await shot("done-dark", dark: true, done)
    try await shot("settings", NavigationStack { SessionsSettingsView(defaultDirectory: "~/work") })
    func line(_ what: WorkingNow?, _ phase: WorkingActivity.Phase = .running, ask: Bool = false, held: Bool = false) -> WorkingIndicator {
      WorkingIndicator(activity: WorkingActivity(
        phase: phase, needsInput: ask, isHeld: held, arrival: what.map { WorkingArrival(what: $0, at: now, sawStart: true) }
      ))
    }
    func orb(_ mood: FloatingCallMood, muted: Bool = false, speaking: Bool = false, tool: String? = nil) -> some View {
      RhoOrbView(config: RhoOrbConfig(mood: mood, isMuted: muted, isSpeaking: speaking, tool: tool), bloom: nil).frame(width: 87, height: 87)
    }
    let orbs = VStack(alignment: .leading, spacing: 14) {
      line(nil)
      line(.using("Reading login.css", looks: true))
      line(.using("Running npm test"))
      line(.answering)
      line(nil, ask: true)
      line(nil, held: true)
      line(nil, .done)
      line(nil, .failed)
      HStack(spacing: 20) { orb(.connecting); orb(.live); orb(.live, speaking: true) }
      HStack(spacing: 20) { orb(.thinking, tool: "bash"); orb(.needsInput); orb(.live, muted: true) }
      RhoOrbView(
        config: RhoOrbConfig(mood: .live, isMuted: false, isSpeaking: true),
        bloom: RhoOrbBloom(center: CGPoint(x: 180, y: 110), radius: 96, bottom: 200, fade: 40)
      ).frame(height: 220)
      Spacer()
    }.padding(.horizontal, 16).padding(.top, 70)
    try await shot("orbs", orbs)
    try await shot("orbs-dark", dark: true, orbs)
    try await shot("orbs-large", large: true, orbs)
  }
}
