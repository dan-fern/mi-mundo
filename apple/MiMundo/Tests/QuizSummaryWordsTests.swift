import MiMundoCore
import XCTest
@testable import MiMundo

/// UX review D10: the end screen says how the answers went in three parts,
/// and the worth line doesn't read as if every answer got full points.
/// Stars and points are unchanged (they're the Rust core's rules).
final class QuizSummaryWordsTests: XCTestCase {
    func testTheFranceSittingReadsInThreeParts() {
        // Name right, capital wrong, flag drawn as a mirror image (¾ credit).
        let tally = resultTally(creditPercents: [100, 0, 75])
        XCTAssertEqual(QuizSummaryWords.tally(tally), "1 right · 1 so close · 1 to learn")
    }

    func testEmptyGroupsAreLeftOutButRightIsAlwaysSaid() {
        XCTAssertEqual(QuizSummaryWords.tally(resultTally(creditPercents: [100, 100])), "2 right")
        XCTAssertEqual(QuizSummaryWords.tally(resultTally(creditPercents: [0, 0, 0])), "0 right · 3 to learn")
        XCTAssertEqual(QuizSummaryWords.tally(resultTally(creditPercents: [50, 100])), "1 right · 1 so close")
    }

    func testTheWorthLineExplainsThePoints() {
        XCTAssertEqual(QuizWorth.note(forAttempt: 1), "First try: worth all the points.")
        XCTAssertEqual(QuizWorth.note(forAttempt: 2), "Second try: worth most of the points.")
        XCTAssertEqual(QuizWorth.note(forAttempt: 3), "Third try: worth half of the points.")
        XCTAssertEqual(QuizWorth.note(forAttempt: 4), "Just for fun: no points this time.")
        XCTAssertEqual(QuizSummaryWords.seeMap, "See my map")
    }

    func testATryIsWorthCoinsSaidInPlainWords() {
        XCTAssertEqual((1...4).map { QuizWorth.coins(forAttempt: $0) }, [4, 3, 2, 0])
        XCTAssertEqual((1...4).map { QuizWorth.spoken(forAttempt: $0) },
                       ["Worth all the points", "Worth most of the points", "Worth half of the points",
                        "Just for fun, no points"])
    }

    func testAGrownUpsButtonStillHasItsFraction() {
        XCTAssertEqual((1...4).map { QuizWorth.short(forAttempt: $0) },
                       ["Full points", "¾ points", "Half points", "Just for fun"])
    }
}
