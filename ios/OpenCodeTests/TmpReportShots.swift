import ComposableArchitecture
import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Temporary, never merged: the report sheet and the reply's row, photographed.
@MainActor
struct TmpReportShots {
  private func shot(_ name: String, dark: Bool = false, large: Bool = false, _ view: some View) async throws {
    guard let folder = ProcessInfo.processInfo.environment["STORE_SHOTS"] else { return }
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(large ? .accessibility1 : .large))
    window.overrideUserInterfaceStyle = dark ? .dark : .light
    window.makeKeyAndVisible()
    try await Task.sleep(for: .seconds(2))
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("report-\(name).png"))
    window.isHidden = true
  }

  @Test func shots() async throws {
    let open = ReplyReportFeature.State(id: "m", reply: "You should be ashamed of that code. Here is how I would do it:\n\n```swift\nlet x = 1\n```\n\nNext time read the manual before you ask.", model: "GLM 5.3 Flash")
    func sheet(_ change: (inout ReplyReportFeature.State) -> Void = { _ in }) -> some View {
      var state = open
      change(&state)
      return ReplyReportView(store: Store(initialState: state) { ReplyReportFeature() })
    }
    try await shot("open", sheet())
    try await shot("ready-dark", dark: true, sheet { $0.reason = .hate; $0.note = "It insulted me." })
    try await shot("failed-large", large: true, sheet { $0.reason = .hate; $0.failed = true })
    try await shot("sent", sheet { $0.reference = "RB-20261223-ABCDEFGH" })
  }
}
