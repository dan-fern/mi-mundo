import XCTest
@testable import MiMundo

/// When drawings were last looked at, on this iPad (`DrawingsLooked`). What
/// counts as new after that is the Rust core's `new_drawings`, tested there.
final class DrawingsLookedTests: XCTestCase {
    func testTheFirstLaunchStartsCountingAndLaterOnesDoNotMoveIt() throws {
        let suite = "DrawingsLookedTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Date(timeIntervalSinceReferenceDate: 1_000)

        DrawingsLooked.start(defaults: defaults, now: first)
        XCTAssertEqual(defaults.double(forKey: DrawingsLooked.key), 1_000, "Older drawings aren't new")
        DrawingsLooked.start(defaults: defaults, now: first.addingTimeInterval(60))
        XCTAssertEqual(defaults.double(forKey: DrawingsLooked.key), 1_000, "A relaunch isn't a look")
        DrawingsLooked.mark(defaults: defaults, now: first.addingTimeInterval(120))
        XCTAssertEqual(defaults.double(forKey: DrawingsLooked.key), 1_120)

        // The clock was ahead when they were opened, and is right again.
        DrawingsLooked.start(defaults: defaults, now: first.addingTimeInterval(30))
        XCTAssertEqual(defaults.double(forKey: DrawingsLooked.key), 1_030)
    }
}
