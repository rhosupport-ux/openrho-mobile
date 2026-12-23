import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Temporary, never merged: the pill's sentences and the picker's rows, photographed.
@MainActor
struct TmpAwayShots {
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
    try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("away-\(name).png"))
    window.isHidden = true
  }

  @Test func shots() async throws {
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "", password: "", name: "MyBabyGirl")
    let pills = VStack(spacing: 24) {
      ForEach(Array([ServerAbsence.Reason.closed, .switchedOff, .lost, .notConnected, .noInternet].enumerated()), id: \.offset) { _, reason in
        ServerConnectionPill(notice: ServerConnectionNotice(
          status: .disconnected, credentialsRejected: false, errorMessage: nil, server: server, isSwitching: false,
          absence: ServerAbsence(reason: reason, lastSeen: .now.addingTimeInterval(-7_300))
        )!) { _ in }
      }
      ServerConnectionPill(notice: ServerConnectionNotice(kind: .reconnecting, serverName: "MyBabyGirl")) { _ in }
    }.padding(.horizontal, 16)
    try await shot("pills", pills)
    try await shot("pills-dark", dark: true, pills)
    try await shot("pills-large", large: true, pills)
    func row(_ name: String, _ provider: String?, _ context: Int?, _ sees: Bool, _ level: String?) -> OnePickerRowItem {
      let model = OpenCodeModel(
        modelID: name, providerID: "rhobear", name: name, inputs: sees ? ["text", "image"] : ["text"], contextLimit: context,
        variants: level == nil ? [] : ["low", "medium", "high"]
      )
      return OnePickerRowItem(
        sectionID: "s", idPrefix: "model-row", model: model, shortName: name, providerTitle: "RHOBEAR", providerSubtitle: provider,
        isCurrent: context == 131_072, isFavorite: false, inFavoritesSection: false, isAdjustable: level != nil, shownLevel: level,
        levelLabel: ModelLevelScale(model).label(level), hasParsedSearchLevel: false, showsArc: true, rowHeight: 50, levelAlpha: 0.6
      )
    }
    let list = OnePickerListView(
      sections: [OnePickerSectionSnapshot(id: "s", title: "All Models", rows: [
        row("Muse Glimmer 30B", "RHOBEAR", 131_072, true, "medium"), row("GLM 5.3", "RHOBEAR", 1_048_576, false, "high"),
        row("Phi-4", nil, 16_384, false, nil), row("Ling 3.0 Flash VL", nil, nil, true, nil), row("Unknown", nil, nil, false, nil),
      ])],
      openGeneration: 1, scrollDisabled: false, bottomFooterRow: nil, actions: OnePickerListActions()
    )
    try await shot("rows", list)
    try await shot("rows-dark", dark: true, list)
    try await shot("rows-large", large: true, list)
  }
}
