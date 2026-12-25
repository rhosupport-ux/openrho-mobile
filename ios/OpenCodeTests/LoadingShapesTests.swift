import Testing
import UIKit
@testable import OpenCode

@MainActor
struct LoadingShapesTests {
  private func bar(rightToLeft: Bool = false, trailing: Bool = false, reducedMotion: Bool = false, wait: Double = LoadingShapes.wait) throws -> (LoadingBarView, UIView, CALayer, UIWindow) {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
    let view = LoadingBarView(frame: CGRect(x: 0, y: 0, width: 200, height: 12))
    view.semanticContentAttribute = rightToLeft ? .forceRightToLeft : .forceLeftToRight
    view.configure(fraction: 0.5, isTrailing: trailing, reducedMotion: reducedMotion, wait: wait)
    window.isHidden = false
    window.addSubview(view)
    view.layoutIfNeeded()
    let grey = try #require(view.subviews.first)
    return (view, grey, try #require(grey.layer.sublayers?.first), window)
  }

  @Test func theLightRunsInReadingDirectionAndTheBarStartsThere() throws {
    for rightToLeft in [false, true] {
      let (_, grey, sweep, window) = try bar(rightToLeft: rightToLeft)
      defer { window.isHidden = true }
      let light = try #require(sweep.animation(forKey: "sweep") as? CABasicAnimation)
      let from = try #require(light.fromValue as? CGFloat), to = try #require(light.toValue as? CGFloat)
      #expect((to > from) == !rightToLeft)
      #expect(light.duration == 1.8)
      #expect(grey.frame.minX == (rightToLeft ? 100 : 0))
    }
    let (_, asked, _, window) = try bar(trailing: true)
    defer { window.isHidden = true }
    #expect(asked.frame == CGRect(x: 100, y: 0, width: 100, height: 12))
  }

  @Test func aFastAnswerNeverFlashesAndReduceMotionStandsStill() throws {
    let (view, _, _, window) = try bar()
    defer { window.isHidden = true }
    let appear = try #require(view.layer.animation(forKey: "appear") as? CABasicAnimation)
    #expect(appear.fillMode == .backwards && appear.fromValue as? Int == 0)
    #expect(appear.duration == 0.2)
    let (still, _, sweep, second) = try bar(reducedMotion: true)
    defer { second.isHidden = true }
    #expect(sweep.animation(forKey: "sweep") == nil)
    #expect(still.layer.animation(forKey: "appear") != nil, "the wait stays")
    let (tapped, _, _, third) = try bar(wait: 0)
    defer { third.isHidden = true }
    #expect(tapped.layer.animation(forKey: "appear") == nil)
  }
}
