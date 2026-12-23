import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Temporary, never merged: the Working line's states, photographed.
@MainActor
struct TmpLineShots {
  private func shot(_ name: String, dark: Bool = false, large: Bool = false, _ view: some View) async throws {
    guard let folder = ProcessInfo.processInfo.environment["STORE_SHOTS"] else { return }
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(large ? .accessibility1 : .large))
    window.overrideUserInterfaceStyle = dark ? .dark : .light
    window.makeKeyAndVisible()
    try await Task.sleep(for: .seconds(3))
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("line-\(name).png"))
    window.isHidden = true
  }

  @Test func shots() async throws {
    let now = Date()
    func ago(_ seconds: Double) -> Date { now.addingTimeInterval(-seconds) }
    func line(_ what: WorkingNow, _ seconds: Double = 8, held: Bool = false, checking: Bool = false) -> some View {
      WorkingLineRow(activity: WorkingActivity(isHeld: held, arrival: WorkingArrival(what: what, at: ago(seconds), sawStart: true), isChecking: checking))
    }
    let all = VStack(alignment: .leading, spacing: 12) {
      line(.waiting)
      line(.thinking(LiveThought(since: ago(252), heard: now)))
      line(.using("Reading weekend-shop.example"))
      line(.using("Running npm run build --workspace p…"), 125)
      line(.answering, 1)
      line(.thinking(LiveThought(since: ago(252), heard: ago(34))))
      line(.thinking(LiveThought(since: ago(252), heard: ago(34))), checking: true)
      line(.waiting, held: true)
      WorkingLineRow(activity: WorkingActivity(needsInput: true))
      WorkingLineRow(activity: WorkingActivity(phase: .done, finaleStartedAt: AnimationTimeScale.shared.referenceNow() + 1_000, handsOffToCopy: true))
      Spacer()
    }.padding(.horizontal, 16).padding(.top, 70)
    try await shot("all", all)
    try await shot("all-dark", dark: true, all)
    try await shot("all-large", large: true, all)
  }
}
