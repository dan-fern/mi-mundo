import XCTest
@testable import MiMundo

/// UX review D2: points won in a quiz and points to spend look and read
/// differently, and neither borrows the star of the star rating.
final class PointsStyleTests: XCTestCase {
    func testQuizPointsAndTheBalanceHaveTheirOwnIconsAndNeitherIsAStar() {
        XCTAssertNotEqual(PointsStyle.earnedSymbol, PointsStyle.spendSymbol)
        for symbol in [PointsStyle.earnedSymbol, PointsStyle.spendSymbol] {
            XCTAssertFalse(symbol.hasPrefix("star"), symbol)
        }
        XCTAssertTrue(PointsStyle.ratingSymbol.hasPrefix("star"))
    }

    func testTheWordsSayWhichPointsTheyAre() {
        XCTAssertEqual(PointsStyle.thisQuiz(21), "+21 this quiz")
        XCTAssertEqual(PointsStyle.thisQuizSpoken(21), "21 points this quiz")
        XCTAssertEqual(PointsStyle.thisQuiz(0, tryOnly: true), "+0 this try")
        XCTAssertEqual(PointsStyle.thisQuizSpoken(9, tryOnly: true), "9 points this try")
        XCTAssertEqual(PointsStyle.earned(21), "+21 points")
        XCTAssertEqual(PointsStyle.toSpend(53, compact: false), "53 to spend")
        XCTAssertEqual(PointsStyle.toSpend(53, compact: true), "53")
        XCTAssertEqual(PointsStyle.shopSpoken(53), "Rewards shop, 53 points to spend")
    }
}
