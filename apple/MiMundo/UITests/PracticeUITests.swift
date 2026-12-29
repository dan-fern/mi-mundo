import XCTest

/// Practice suggestions on a kid's page (§5.1). Uses the launch helpers in
/// MiMundoUITests.swift. Main and nightly only, like ParentUITests.swift.
extension MiMundoUITests {
    /// A parent adds a suggested quiz, moves a queued one up and finds the
    /// practice quiz marked "Once" in the queue.
    func testAParentSetsUpAPracticeQuizAndPlaysAQueuedOneNext() {
        let app = launch(seeded: true, practice: true)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pat'")).firstMatch)
        enterPIN("1234", in: app)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Kit'")).firstMatch)

        let list = app.collectionViews["kidStats"]
        XCTAssertTrue(list.waitForExistence(timeout: patient), "Kit's page")
        let setUp = list.buttons["Set up quiz: Balkans"]
        for _ in 0..<4 where !setUp.isHittable { list.swipeUp() }
        tap(setUp)
        XCTAssertTrue(app.navigationBars["New quiz"].waitForExistence(timeout: patient), "The editor opens")
        tap(app.navigationBars["New quiz"].buttons["Add"])

        // Added right after today's, so there's nothing left to press.
        let comesNext = list.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "\u{201C}Practice: Balkans\u{201D} comes up next")).firstMatch
        XCTAssertTrue(comesNext.waitForExistence(timeout: patient), "The row says it comes up next")
        XCTAssertTrue(setUp.waitForNonExistence(timeout: patient), "No button on that row")
        XCTAssertFalse(list.buttons["Play it next: Balkans"].exists)

        let playNext = list.buttons["Play it next: Central America"]
        for _ in 0..<4 where !playNext.isHittable { list.swipeUp() }
        tap(playNext)
        XCTAssertTrue(playNext.waitForNonExistence(timeout: patient), "Now the next one")
        let movedUp = list.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "\u{201C}Central America\u{201D} comes up next")).firstMatch
        XCTAssertTrue(movedUp.waitForExistence(timeout: patient), "The row says so")

        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Quiz queue'")).firstMatch)
        let practice = app.buttons.matching(NSPredicate(
            format: "label CONTAINS 'Practice: Balkans' AND label CONTAINS 'Played once'")).firstMatch
        XCTAssertTrue(practice.waitForExistence(timeout: patient), "The practice quiz is marked Once")
    }
}
