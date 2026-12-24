import Foundation
import SwiftUI
import Testing
import UIKit
@testable import OpenCode

@MainActor
struct SuccessMomentTests {
  /// A clock that jumps straight to the end of every wait.
  private final class Time {
    var now = 100.0
    var stops = false
  }

  private final class Heard {
    var checks = 0
    var failures = 0
    var finishes: [Double] = []
  }

  private let time = Time()
  private let heard = Heard()

  private func run(_ celebration: Celebration = .big) -> SuccessRun {
    let time = time
    return SuccessRun(celebration: celebration, colors: 5, now: { time.now }, sleep: { left in
      if time.stops { throw CancellationError() }
      time.now += left
    })
  }

  private func play(_ run: SuccessRun, _ state: SuccessState, isVisible: Bool = true, reduceMotion: Bool = false) async {
    let heard = heard, time = time
    await run.play(
      state, isVisible: isVisible, reduceMotion: reduceMotion,
      announce: { _, urgent in if urgent { heard.failures += 1 } else { heard.checks += 1 } }, finished: { heard.finishes.append(time.now) }
    )
  }

  @Test func aProvenConnectionTapsOnceCelebratesAndLeavesOnce() async {
    let run = run()
    #expect(!run.hasChecked)
    await play(run, .connecting(words: "Connecting", done: 0, of: 1))
    run.finish { heard.finishes.append(0) }
    #expect(heard.finishes.isEmpty, "a tap while it connects ends nothing")
    #expect(run.confetti == nil)
    let connected = time.now
    await play(run, .connected(words: "Connected to Studio"))
    #expect(heard.checks == 1)
    #expect(run.confetti?.pieces.count == 70)
    #expect(heard.finishes.count == 1)
    #expect((heard.finishes.first ?? 0) - connected >= 1.99 - 1e-9)
    #expect(!run.isMoving)
    run.finish { heard.finishes.append(0) }
    #expect(heard.finishes.count == 1, "a late tap doesn't leave twice")
  }

  @Test func aTapAfterTheSuccessLeavesAtOnceAlsoWithReducedMotion() async {
    let run = run()
    time.stops = true
    await play(run, .connected(words: "Connected"), reduceMotion: true)
    #expect(heard.checks == 1)
    #expect(run.confetti == nil)
    #expect(heard.finishes.isEmpty)
    run.finish { heard.finishes.append(0) }
    #expect(heard.finishes.count == 1)
  }

  @Test func nothingPlaysWhileNobodyCanSeeIt() async {
    let run = run(.small)
    await play(run, .connected(words: "Connected"), isVisible: false)
    #expect(!run.hasSucceeded)
    #expect(heard.checks == 0 && heard.finishes.isEmpty)
    await play(run, .connected(words: "Connected"))
    #expect(heard.checks == 1 && heard.finishes.count == 1)
    #expect(run.confetti?.pieces.count == 18)
  }

  @Test func aFailureSaysSoOnceAndNeverChecksOrLeaves() async {
    let run = run()
    await play(run, .connecting(words: "Connecting", done: 1, of: 3))
    await play(run, .failed(words: "Couldn’t reach Studio"))
    await play(run, .failed(words: "Couldn’t reach Studio"), isVisible: false)
    #expect(heard.failures == 1)
    #expect(heard.checks == 0 && heard.finishes.isEmpty)
    #expect(run.confetti == nil)
  }

  /// Eight moments side by side, for a look, where STORE_SHOTS says.
  @Test func drawsTheCircleTheCheckAndTheConfetti() throws {
    var timeline = SuccessTimeline(startedAt: 0)
    var cells: [(SuccessTimeline.Frame, Double?)] = []
    for at in [0.0, 0.5, 1.0, 1.15, 1.35, 1.6, 2.0, 2.6] {
      if at == 0 { timeline.step(0, of: 2, at: at) }
      if at == 0.5 { timeline.step(1, of: 2, at: at) }
      if at == 1 { timeline.succeed(at: at) }
      cells.append((timeline.frame(at: at), timeline.checkedAt.map { at - $0 }))
    }
    let strip = VStack(spacing: 0) {
      ForEach([Celebration.big, .small], id: \.self) { size in
        HStack(spacing: 0) {
          ForEach(cells.indices, id: \.self) { index in
            ZStack {
              SuccessMark(frame: cells[index].0).frame(width: 70, height: 70)
              if let time = cells[index].1, time >= 0 {
                ConfettiView(
                  confetti: size == .big ? .fall(colors: 5, seed: 7) : .burst(colors: 5, seed: 7),
                  time: time, colors: SuccessMoment.pieces
                )
                .frame(width: size == .big ? 130 : 210, height: size == .big ? 240 : 210)
              }
            }
            .frame(width: 130, height: 240)
          }
        }
      }
    }
    .background(.white)
    let renderer = ImageRenderer(content: strip)
    renderer.scale = 2
    let image = try #require(renderer.uiImage)
    #expect(image.size == CGSize(width: 1040, height: 480))
    if let folder = ProcessInfo.processInfo.environment["STORE_SHOTS"] {
      try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
      try #require(image.pngData()).write(to: URL(filePath: folder).appending(path: "success-moment.png"))
    }
  }
}
