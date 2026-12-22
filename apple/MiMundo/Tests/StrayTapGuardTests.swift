import XCTest
@testable import MiMundo

/// "Pick it from four instead" appears where "Next question" was: taps in
/// the first moment after it shows are ignored.
final class StrayTapGuardTests: XCTestCase {
    func testTapsRightAfterTheButtonsAppearAreIgnored() {
        let shown = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertFalse(StrayTapGuard.accepts(shownAt: shown, now: shown))
        XCTAssertFalse(StrayTapGuard.accepts(shownAt: shown, now: shown + 0.3), "a double tap's second tap")
        XCTAssertTrue(StrayTapGuard.accepts(shownAt: shown, now: shown + StrayTapGuard.delay))
        XCTAssertTrue(StrayTapGuard.accepts(shownAt: shown, now: shown + 5))
    }

    func testTheWaitIsShortEnoughNotToFeelBroken() {
        XCTAssertGreaterThanOrEqual(StrayTapGuard.delay, 0.4, "longer than a double tap")
        XCTAssertLessThanOrEqual(StrayTapGuard.delay, 1.0, "short enough not to notice")
    }
}
