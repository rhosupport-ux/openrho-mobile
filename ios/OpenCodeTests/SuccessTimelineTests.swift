import Foundation
import Testing
@testable import OpenCode

struct SuccessTimelineTests {
  private let start = 100.0

  @Test func theCircleMovesOnlyWithRealSteps() {
    var timeline = SuccessTimeline(startedAt: start)
    timeline.step(0, of: 3, at: start)
    #expect(near(timeline.frame(at: start + 1).circle, 0.25), "the tap is the first share")
    #expect(near(timeline.frame(at: start + 60).circle, 0.25), "waiting adds nothing")
    timeline.step(1, of: 3, at: start + 60)
    #expect(near(timeline.frame(at: start + 60).circle, 0.25))
    #expect(near(timeline.frame(at: start + 61).circle, 0.5))
    timeline.step(0, of: 3, at: start + 62)
    #expect(near(timeline.frame(at: start + 63).circle, 0.5), "never back")
    timeline.step(3, of: 3, at: start + 64)
    #expect(timeline.frame(at: start + 90).circle < 1, "only a success closes it")
    #expect(timeline.leavesAt == nil)
    #expect(timeline.frame(at: start + 90).check == 0)
  }

  @Test func aSuccessClosesDrawsTheCheckAndSettles() throws {
    var timeline = SuccessTimeline(startedAt: start)
    timeline.step(0, of: 2, at: start)
    timeline.succeed(at: start + 5)
    #expect(timeline.frame(at: start + 5.2).check == 0, "the check waits for the circle")
    #expect(near(timeline.frame(at: start + 5.25).circle, 1))
    #expect(near(timeline.frame(at: start + 5.5).check, 1))
    #expect(timeline.frame(at: start + 5.64).scale > 1.05)
    #expect(near(timeline.frame(at: start + 6).scale, 1))
    #expect(timeline.restsAt < start + 6)
    #expect(near(try #require(timeline.checkedAt), start + 5.25))
    #expect(near(try #require(timeline.leavesAt), start + 6.99))
  }

  @Test func theMomentIsNeverShorterThanTwoAndAHalfSeconds() throws {
    var timeline = SuccessTimeline(startedAt: start)
    timeline.succeed(at: start + 0.2)
    #expect(near(try #require(timeline.leavesAt), start + 2.5))
  }

  @Test func aSuccessNobodySawWaitsForThem() throws {
    var timeline = SuccessTimeline(startedAt: start)
    timeline.step(0, of: 2, at: start)
    timeline.hold(at: start + 1)
    #expect(near(timeline.frame(at: start + 500).circle, 0.92))
    #expect(timeline.leavesAt == nil)
    timeline.succeed(at: start + 500)
    #expect(near(try #require(timeline.leavesAt), start + 501.99), "the whole moment then plays")
  }

  @Test func aFailureLeavesTheCircleOpenAndNothingChangesItAfter() {
    var timeline = SuccessTimeline(startedAt: start)
    timeline.step(1, of: 3, at: start)
    timeline.fail(at: start + 3)
    let failed = timeline
    timeline.succeed(at: start + 4)
    timeline.step(2, of: 3, at: start + 4)
    timeline.hold(at: start + 4)
    #expect(timeline == failed)
    #expect(timeline.frame(at: start + 9) == .init(circle: 0.5, check: 0, scale: 1))
    #expect(timeline.checkedAt == nil)
  }

  @Test func reducedMotionIsAStillPictureForTheSameTime() throws {
    var timeline = SuccessTimeline(startedAt: start)
    timeline.step(0, of: 1, at: start)
    #expect(timeline.frame(at: start, reduceMotion: true) == .init(circle: 0.5, check: 0, scale: 1))
    timeline.succeed(at: start + 1)
    #expect(timeline.frame(at: start + 1, reduceMotion: true) == .init(circle: 1, check: 1, scale: 1))
    #expect(near(try #require(timeline.leavesAt), start + 2.99))
  }

  @Test func theBigConfettiCrossesTheWindowAndIsGoneInTwoSeconds() throws {
    let confetti = Confetti.fall(colors: 5, seed: 7)
    #expect(confetti == Confetti.fall(colors: 5, seed: 7))
    #expect(confetti.pieces.count == 70)
    #expect(Set(confetti.pieces.map(\.color)) == [0, 1, 2, 3, 4])
    #expect((1.8...2.1).contains(confetti.lasts))
    // A phone that was just paired sees all of it before the app comes in.
    #expect(confetti.lasts <= ResonanceTunables.connectedHold.defaultValue)
    for piece in confetti.pieces {
      #expect(piece.place(at: 0, width: 400, height: 800) == nil)
      #expect(piece.place(at: confetti.lasts + 0.01, width: 400, height: 800) == nil)
      let places = (0...210).compactMap { piece.place(at: Double($0) / 100, width: 400, height: 800) }
      #expect(try #require(places.first).y < 60, "comes in at the top")
      #expect(try #require(places.last).y > 700, "leaves at the bottom")
      #expect(zip(places, places.dropFirst()).allSatisfy { $1.y > $0.y })
    }
  }

  @Test func theSmallConfettiComesOutOfTheCheckAndFades() throws {
    let confetti = Confetti.burst(colors: 5, seed: 7)
    for piece in confetti.pieces {
      let first = try #require(piece.place(at: 0, width: 100, height: 100))
      #expect(near(first.x, 50) && near(first.y, 50))
      let late = try #require(piece.place(at: confetti.lasts * 0.95, width: 100, height: 100))
      #expect(late.opacity < 0.2)
      #expect(max(abs(late.x - 50), abs(late.y - 50)) > 15)
      #expect(piece.place(at: confetti.lasts, width: 100, height: 100) == nil)
    }
  }

  private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
}
