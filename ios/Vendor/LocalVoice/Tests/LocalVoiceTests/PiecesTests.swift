import XCTest

@testable import LocalVoice

final class PiecesTests: XCTestCase {
    func testOneShortSentenceStaysWhole() {
        XCTAssertEqual(pieces("I am on it."), ["I am on it."])
    }

    func testSentencesAreSpokenOneByOne() {
        XCTAssertEqual(
            pieces("The build passed. Nothing else is open!  Shall I send it?"),
            ["The build passed.", "Nothing else is open!", "Shall I send it?"])
    }

    func testALongFirstSentenceIsCutAtItsFirstPauseSoSoundStartsEarly() {
        XCTAssertEqual(
            pieces("The build passed this morning, and nothing else is waiting for you today. Then, later, we go on."),
            ["The build passed this morning,", "and nothing else is waiting for you today.", "Then, later, we go on."])
    }

    func testAPauseAfterAWordOrTwoIsNotWorthACut() {
        let text = "Yes, the build passed this morning and nothing else is waiting for you today."
        XCTAssertEqual(pieces(text), [text])
    }

    func testNumbersAndEmptyTextAreLeftAlone() {
        let price = "It costs 1.5 cents for every 1,000 words you read."
        XCTAssertEqual(pieces(price), [price])
        XCTAssertEqual(pieces("  \n "), [])
    }

    func testPaceIsSecondsOfSoundForEachSecondOfMakingIt() {
        XCTAssertEqual(paceOf(samples: 48_000, rate: 24_000, seconds: 1), 2)
        XCTAssertEqual(paceOf(samples: 24_000, rate: 24_000, seconds: 2), 0.5)
        XCTAssertNil(paceOf(samples: 0, rate: 24_000, seconds: 1))
    }

    private final class Loaded {
        let number: Int
        init(_ number: Int) { self.number = number }
    }

    func testTheVoiceIsLoadedOnceWhileAnyoneHoldsItAndLetGoAfterTheLast() throws {
        var loads = 0
        weak var first: Loaded?
        let kept = Kept<Loaded> {
            loads += 1
            return Loaded(loads)
        }
        do {
            let reading = try kept.open()
            first = reading
            XCTAssertEqual(try kept.open().number, 1)
        }
        kept.close()
        XCTAssertNotNil(first)
        kept.close()
        kept.close()
        XCTAssertNil(first)
        XCTAssertEqual(try kept.open().number, 2)
    }
}
