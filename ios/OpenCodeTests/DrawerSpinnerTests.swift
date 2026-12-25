// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import Testing
import UIKit
@testable import OpenCode

/// The list's orb and Server Flow's placeholder sweep keep moving: back in a
/// window, through cell reuse, after the app was suspended, and never under
/// Reduce Motion.
@MainActor
struct DrawerSpinnerTests {
  private let actions = DrawerListRowActions(
    select: {}, pressed: {}, menu: { UIMenu(children: []) }, beginDrag: { _, _ in }, lifted: { _ in },
    togglePin: {}, rename: {}, toggleRead: {}, archive: {}, delete: {}, movePinUp: {}, movePinDown: {}
  )

  private func row(_ indicator: HomeFeature.State.Indicator, state: AgentState?, reducedMotion: Bool = false) -> DrawerListRow {
    DrawerListRow(
      session: OpenCodeSession(id: "ses_spinner", title: "Spinner", projectID: "project", directory: "/work", updatedAt: .now),
      isPinnedSection: false, selected: false, indicator: indicator, state: state, muted: false, unread: false, isLifted: false,
      time: "Now", project: nil,
      server: OpenCodeServer(url: "https://fixture.invalid", username: "", password: ""),
      reducedMotion: reducedMotion, increasedContrast: false, style: DrawerListStyle()
    )
  }

  private func withWindow(_ body: (UIView) throws -> Void) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 300)
    let root = UIViewController()
    window.rootViewController = root
    window.isHidden = false
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    try body(root.view)
  }

  private func resumeScene() {
    let scene = UIApplication.shared.connectedScenes.first
    NotificationCenter.default.post(name: UIScene.willEnterForegroundNotification, object: scene)
  }

  private func symbol(in view: UIView) -> StateSymbolUIView? {
    view as? StateSymbolUIView ?? view.subviews.lazy.compactMap { self.symbol(in: $0) }.first
  }

  @Test func aRowShowsItsStateAndNothingWhenNotKnown() throws {
    try withWindow { host in
      let style = DrawerListStyle()
      let cell = DrawerListSessionCell(frame: CGRect(x: 0, y: 0, width: 300, height: 64))
      func show(_ row: DrawerListRow) {
        cell.configure(row, actions: actions, pinDrag: nil, iconClient: ProjectIconClient())
        cell.layoutIfNeeded()
      }
      host.addSubview(cell)
      show(row(.running, state: .works))
      let symbol = try #require(self.symbol(in: cell))
      #expect(symbol.name == "works" && symbol.isMoving)
      show(row(.none, state: .done))
      #expect(symbol.name == "done")
      show(row(.running, state: .works, reducedMotion: true))
      #expect(symbol.name == "works" && !symbol.isMoving, "Under Reduce Motion it stands still")
      show(row(.none, state: nil))
      #expect(symbol.name == nil)

      let traits = cell.traitCollection
      #expect(
        DrawerListSessionCell.height(for: row(.none, state: nil), traits: traits) == style.rowHeight + style.row.rowGap,
        "Not known takes no room"
      )
    }
  }

  @Test func theServerFlowSweepComesBackToo() throws {
    try withWindow { host in
      let style = DrawerListStyle()
      let cell = DrawerListGhostCell(frame: CGRect(x: 0, y: 0, width: 300, height: style.rowHeight + style.row.rowGap))
      cell.configure(index: 0, style: style, reducedMotion: false, waits: false)
      host.addSubview(cell)
      cell.layoutIfNeeded()
      let sweep = try #require(cell.contentView.subviews.first?.subviews.first?.layer.sublayers?.first)
      let stalled = try #require(sweep.animation(forKey: "sweep") as? CABasicAnimation)
      #expect(stalled.isRemovedOnCompletion == false, "Suspension doesn't take it off")
      resumeScene()
      #expect(sweep.animation(forKey: "sweep") !== stalled)

      cell.prepareForReuse()
      cell.configure(index: 1, style: style, reducedMotion: false, waits: false)
      cell.layoutIfNeeded()
      #expect(sweep.animation(forKey: "sweep") != nil, "A reused placeholder sweeps again")

      cell.configure(index: 0, style: style, reducedMotion: true, waits: false)
      cell.layoutIfNeeded()
      #expect(sweep.animation(forKey: "sweep") == nil, "Held under Reduce Motion")
    }
  }
}
