import PhoneModelsBench
import XCTest

/// One test per question, so a run that iOS ends for memory costs only its own answer. The most wanted answer first.
/// The first run (23 Dec, iPhone 16 Pro) measured speed, asks and staying alive for the 2B and the 4B: SPIKE.md.
final class SpikeTests: XCTestCase {
  override func setUp() { continueAfterFailure = true; executionTimeAllowance = 1500 }

  func test1BigLongChat() async throws { try await longChat(.big, .graphics) }
  func test2OtherSpeed() async throws { try await speed(.other, .graphics) }
  func test3OtherLongChat() async throws { try await longChat(.other, .graphics) }
  func test4BigCall() async throws { try await call(.big, .graphics, .plain) }
  func test5OtherCall() async throws { try await call(.other, .graphics, .examples) }
}
