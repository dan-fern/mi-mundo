import XCTest

/// The parent's screens and the Explore map. These use the launch helpers in
/// MiMundoUITests.swift. Not in the PR smoke set: they run on main, nightly
/// and with the `full-ui` label.
extension MiMundoUITests {
    /// Parent home → PIN, from "Who's playing?".
    private func enterParentHome(_ app: XCUIApplication) {
        // Still sliding in when it is reached by "Switch player".
        tapOnceStill(app.buttons["Pat, grown-up, needs PIN"])
        enterPIN("1234", in: app)
    }

    /// About 30–50 s.
    func testAParentAddsAReward() {
        let app = launch(seeded: true)
        enterParentHome(app)
        tap(app.buttons["Rewards"])
        tap(app.buttons["Add a reward"])
        let name = app.textFields["rewardName"]
        tap(name)
        name.typeText("Kite")
        tap(app.buttons["Add"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Kite' AND label CONTAINS '100 points'"))
            .firstMatch.waitForExistence(timeout: patient), "The reward is in the shop")
    }

    /// A kid draws a flag, then a parent overrules the app. About 75–90 s.
    func testAParentReviewsAFlagDrawing() {
        let app = launch(seeded: true, voiceOver: true)
        startQuiz(app)
        answerNameAndCapital(app)
        tap(app.buttons["Start drawing"])
        // One line is not France's flag, so the app marks it wrong.
        let canvas = app.otherElements["Drawing canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: patient))
        draw(on: canvas)
        tap(app.buttons["Check my flag"])
        // Back on the card, then the quiz's end screen: one country only.
        tap(app.buttons["Done"])
        XCTAssertTrue(app.staticTexts["France test"].waitForExistence(timeout: patient))
        XCTAssertTrue(app.buttons["See my map"].waitForExistence(timeout: patient), "The end screen")
        tap(app.buttons["Done"])

        tap(app.buttons["Switch player"].firstMatch)
        // The confirmation: a popover on iPad (an action sheet elsewhere).
        let confirm = app.popovers.buttons["Switch player"]
        tap(confirm.waitForExistence(timeout: 5) ? confirm : app.sheets.buttons["Switch player"])
        enterParentHome(app)
        let waiting = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 new flag drawing'")).firstMatch
        tap(waiting)
        let byApp = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Not right (the app)'")).firstMatch
        XCTAssertTrue(byApp.waitForExistence(timeout: patient), "The app's verdict is shown")
        // Looking is enough: go back before giving a verdict.
        tap(app.navigationBars["Flag drawings"].buttons.firstMatch)
        XCTAssertTrue(app.buttons["Rewards"].waitForExistence(timeout: patient), "Parent home")
        XCTAssertTrue(waiting.waitForNonExistence(timeout: patient), "Looked at, so no longer waiting")

        tap(app.buttons["Flag drawings"])
        tap(app.buttons["Change the verdict for France"])
        tap(app.buttons["Mark right"])
        let byParent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Right (you)'")).firstMatch
        XCTAssertTrue(byParent.waitForExistence(timeout: patient), "The parent's verdict replaces it")
    }

    /// A bought reward waits at the top of parent home, and the screen it
    /// opens stays open once that row has gone.
    func testABoughtRewardWaitsForAGrownUp() {
        let app = launch(seeded: true, rewards: true)
        tap(app.buttons["Kit"])
        tap(app.buttons["Rewards shop, 20 points to spend"])
        tap(app.buttons["Sticker, 15 points"])
        tap(app.buttons["Yes, get it!"])
        tap(app.buttons["Yay!"])
        tap(app.buttons["Done"])
        tap(app.buttons["Switch player"])
        let confirm = app.popovers.buttons["Switch player"]
        tap(confirm.waitForExistence(timeout: 5) ? confirm : app.sheets.buttons["Switch player"])
        enterParentHome(app)

        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Kit bought Sticker'")).firstMatch)
        tap(app.buttons["Kit's Sticker given"])
        let empty = app.staticTexts["Nothing to hand out right now."]
        XCTAssertTrue(empty.waitForExistence(timeout: patient))
        sleep(2)
        XCTAssertTrue(app.navigationBars["Rewards"].exists && empty.exists, "Still on Rewards")
    }

    /// The Explore map: tap a country, read its card, close it. About 15–45 s.
    func testExploreMapOpensAndClosesACountryCard() {
        let app = launch(seeded: true, voiceOver: true)
        tap(app.buttons["Kit"])
        // With the VoiceOver list on, a country in view is a button.
        tap(app.buttons["Niger"].firstMatch)
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: patient), "The card opens")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Niamey'")).firstMatch
            .waitForExistence(timeout: patient), "It names the capital")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: patient), "The card closes")
    }

    /// A long card at the largest text size, where there's least room: it
    /// scrolls, and the top bar stays put. About 20–40 s.
    func testALongCountryCardLeavesTheTopBarAndCloseInReach() {
        let app = launch(seeded: true, voiceOver: true, textSize: "AccessibilityXXXL")
        tap(app.buttons["Kit"])
        let board = app.buttons["boardButton"]
        XCTAssertTrue(board.waitForExistence(timeout: patient), "Kit's home")
        // The bar has another size in portrait: measure it after the turn.
        turn(app, to: .landscapeLeft)
        let country = app.buttons["Democratic Republic of the Congo"].firstMatch
        XCTAssertTrue(country.waitForExistence(timeout: patient))
        let boardBefore = board.frame
        tap(country)
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: patient), "The card opens")
        XCTAssertEqual(board.frame, boardBefore, "The card doesn't move the top bar")
        XCTAssertTrue(board.isHittable && close.isHittable)

        let places = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Garamba'")).firstMatch
        let card = app.scrollViews.containing(.button, identifier: "Read aloud").firstMatch
        for _ in 0..<4 where places.frame.maxY > card.frame.maxY { card.swipeUp() }
        XCTAssertLessThanOrEqual(places.frame.maxY, card.frame.maxY, "The end of the card can be reached")
        XCTAssertTrue(close.isHittable, "Close stays put while the card scrolls")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: patient), "The card closes")
    }

    /// With no quiz, parent home's empty line opens the editor. About 20 s.
    func testNoQuizTodayOpensTheQuizEditor() {
        let app = launch(seeded: true, noQuiz: true)
        enterParentHome(app)
        tap(app.buttons["No quiz today. Add one to the queue."])
        XCTAssertTrue(app.navigationBars["New quiz"].waitForExistence(timeout: patient), "The editor opens")
    }
}
