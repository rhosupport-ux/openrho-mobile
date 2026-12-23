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

  private func row(_ indicator: HomeFeature.State.Indicator, reducedMotion: Bool = false) -> DrawerListRow {
    DrawerListRow(
      session: OpenCodeSession(id: "ses_spinner", title: "Spinner", projectID: "project", directory: "/work", updatedAt: .now),
      isPinnedSection: false, selected: false, indicator: indicator, muted: false, unread: false, isLifted: false,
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

  @Test func theOrbMovesOnlyInAWindow() throws {
    try withWindow { host in
      let orb = DrawerListOrb(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
      orb.isWorking = true
      #expect(!orb.isMoving, "Nothing moves off screen")
      host.addSubview(orb)
      #expect(orb.isMoving)
      orb.removeFromSuperview()
      #expect(!orb.isMoving)
      host.addSubview(orb)
      #expect(orb.isMoving, "Back in a window, it moves again")
      orb.isStill = true
      #expect(!orb.isMoving, "Still under Reduce Motion")
      orb.isStill = false
      orb.isWorking = false
      #expect(!orb.isMoving)
    }
  }

  @Test func aReusedRowKeepsItsOrbMoving() throws {
    try withWindow { host in
      let style = DrawerListStyle()
      let cell = DrawerListSessionCell(frame: CGRect(x: 0, y: 0, width: 300, height: style.rowHeight + style.row.rowGap))
      func show(_ row: DrawerListRow) { cell.configure(row, actions: actions, pinDrag: nil, iconClient: ProjectIconClient()) }
      show(row(.running))
      host.addSubview(cell)
      var stack: [UIView] = [cell], found: DrawerListOrb?
      while let view = stack.popLast() {
        if let view = view as? DrawerListOrb { found = view }
        stack += view.subviews
      }
      let orb = try #require(found)
      #expect(orb.isMoving)
      cell.prepareForReuse()
      show(row(.running))
      #expect(orb.isMoving, "Reused for another busy row, it still moves")
      show(row(.unread))
      #expect(!orb.isMoving)
      show(row(.running, reducedMotion: true))
      #expect(!orb.isMoving && orb.isWorking, "Under Reduce Motion it stands still")
    }
  }

  @Test func theServerFlowSweepComesBackToo() throws {
    try withWindow { host in
      let style = DrawerListStyle()
      let cell = DrawerListGhostCell(frame: CGRect(x: 0, y: 0, width: 300, height: style.rowHeight + style.row.rowGap))
      cell.configure(index: 0, style: style, reducedMotion: false)
      host.addSubview(cell)
      cell.layoutIfNeeded()
      let sweep = try #require(cell.contentView.subviews.first?.layer.sublayers?.first)
      let stalled = try #require(sweep.animation(forKey: "sweep") as? CABasicAnimation)
      #expect(stalled.isRemovedOnCompletion == false, "Suspension doesn't take it off")
      resumeScene()
      #expect(sweep.animation(forKey: "sweep") !== stalled)

      cell.prepareForReuse()
      cell.configure(index: 1, style: style, reducedMotion: false)
      cell.layoutIfNeeded()
      #expect(sweep.animation(forKey: "sweep") != nil, "A reused placeholder sweeps again")

      cell.configure(index: 0, style: style, reducedMotion: true)
      cell.layoutIfNeeded()
      #expect(sweep.animation(forKey: "sweep") == nil, "Held under Reduce Motion")
    }
  }
}
