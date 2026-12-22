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
        XCTAssertEqual(QuizWorth.note(forAttempt: 1), "This was your first try, so your answers earned full points.")
        XCTAssertTrue(QuizWorth.note(forAttempt: 2).contains("three quarters"))
        XCTAssertTrue(QuizWorth.note(forAttempt: 3).contains("half points"))
        XCTAssertTrue(QuizWorth.note(forAttempt: 4).contains("no points"))
        XCTAssertEqual(QuizSummaryWords.seeMap, "See my map")
    }
}
