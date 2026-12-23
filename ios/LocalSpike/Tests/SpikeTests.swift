import PhoneModelsBench
import XCTest

/// One test per question, so a run that iOS ends for memory costs only its own answer. In order, small model first.
final class SpikeTests: XCTestCase {
  override func setUp() { continueAfterFailure = true; executionTimeAllowance = 1500 }

  func test1SmallSpeed() async throws { try await speed(.small, .graphics) }
  func test2SmallMailOnProcessor() async throws { try await oneMail(.small) }
  func test3SmallAsks() async throws { try await twentyAsks(.small, .graphics) }
  func test4SmallKeepsGoing() async throws { try await keepGoing(.small, minutes: 5) }
  func test5BigSpeed() async throws { try await speed(.big, .graphics) }
  func test5BigSpeedThenSearch() async throws { try await oneSearch(.big, .graphics) }
  func test6BigAsks() async throws { try await twentyAsks(.big, .graphics) }
  func test7BigKeepsGoing() async throws { try await keepGoing(.big, minutes: 4) }
}
