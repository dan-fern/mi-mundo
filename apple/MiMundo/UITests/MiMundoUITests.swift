import XCTest

/// Smoke flows through the real UI. The app is launched with
/// `-uiTesting` (fresh in-memory store); `-uiTestSeed` adds a parent, a kid
/// and a one-country quiz about France (see UITestLaunch.swift).
@MainActor
final class MiMundoUITests: XCTestCase {
    let patient: TimeInterval = 30

    override func setUp() {
        continueAfterFailure = false
    }

    func launch(seeded: Bool, rewards: Bool = false, twoCountries: Bool = false,
                        versus: Bool = false, stats: Bool = false, voiceOver: Bool = false,
                        noQuiz: Bool = false, longTitle: Bool = false, practice: Bool = false,
                        textSize: String? = nil) -> XCUIApplication {
        // A test that failed mid-turn leaves the iPad in landscape.
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        // One at a time: CI's older Xcode gives up on them as one long sum.
        var arguments: [String] = ["-uiTesting"]
        if seeded { arguments.append("-uiTestSeed") }
        if rewards { arguments.append("-uiTestRewards") }
        if twoCountries { arguments += ["-uiTestTwoCountries", "-uiTestVoiceOver"] }
        if versus { arguments.append("-uiTestVersus") }
        if stats { arguments.append("-uiTestStats") }
        if practice { arguments.append("-uiTestPractice") }
        if voiceOver { arguments.append("-uiTestVoiceOver") }
        if noQuiz { arguments.append("-uiTestNoQuiz") }
        if longTitle { arguments.append("-uiTestLongTitle") }
        if let textSize {
            arguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)"]
        }
        app.launchArguments = arguments
        app.launch()
        return app
    }

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: patient), "Missing: \(element)", file: file, line: line)
        element.tap()
    }

    /// Taps an element that may be moving, once it has stayed put for a second.
    func tapOnceStill(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: patient), "Missing: \(element)", file: file, line: line)
        let deadline = Date.now.addingTimeInterval(patient)
        var frame = element.frame
        var still = Date.now
        while Date.now.timeIntervalSince(still) < 1, Date.now < deadline {
            let now = element.frame
            if now != frame {
                frame = now
                still = .now
            }
        }
        element.tap()
    }

    func enterPIN(_ pin: String, in app: XCUIApplication) {
        for digit in pin { tap(app.buttons[String(digit)]) }
    }

    /// Turns the iPad to landscape and back; `screen` must follow each time.
    private func turnBothWays(_ app: XCUIApplication, showing screen: XCUIElement,
                              file: StaticString = #filePath, line: UInt = #line) {
        for landscape in [true, false] {
            XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
            let deadline = Date.now.addingTimeInterval(patient)
            var followed = false
            while !followed, Date.now < deadline {
                let window = app.windows.firstMatch.frame
                followed = (window.width > window.height) == landscape
                    && screen.exists && window.contains(screen.frame)
            }
            XCTAssertTrue(followed, "Not on screen after the turn (landscape: \(landscape))", file: file, line: line)
        }
    }

    /// Seeded app → kid home → today's quiz → France's first question.
    func startQuiz(_ app: XCUIApplication) {
        tap(app.buttons["Kit"])
        tap(app.buttons["Play today's quiz"])
        tap(app.buttons["Find one for me"])
    }

    /// Picks an answer and confirms it: a tap only selects (beta feedback:
    /// stray taps were answering), "Check my answer" sends it.
    private func answer(_ choice: XCUIElement, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        // Every question starts with nothing selected (a pick from the last
        // question must not carry over), so the confirm button can't be used.
        let unpicked = app.buttons["Pick an answer"]
        XCTAssertTrue(unpicked.waitForExistence(timeout: patient), "Nothing selected yet", file: file, line: line)
        XCTAssertFalse(unpicked.isEnabled, file: file, line: line)
        let check = app.buttons["Check my answer"]
        tap(choice)
        XCTAssertTrue(check.waitForExistence(timeout: patient))
        XCTAssertTrue(check.isEnabled, "Selecting an answer enables Check")
        check.tap()
    }

    /// Answers the name and capital questions of the seeded quiz correctly.
    func answerNameAndCapital(_ app: XCUIApplication) {
        // In the card: with `voiceOver`, the map under the quiz lists it too.
        answer(app.scrollViews.buttons["France"], in: app)
        tap(app.buttons["Next question"])
        answer(app.buttons["Paris"], in: app)
        tap(app.buttons["Next question"])
    }

    // 1. First run: parent, then a kid, then the kid's home.
    func testFirstRunCreatesParentAndKidAndReachesKidHome() {
        let app = launch(seeded: false)

        let parentName = app.textFields["Your name"]
        tap(parentName)
        parentName.typeText("Pat")
        tap(app.buttons["Next"])
        enterPIN("1234", in: app) // choose
        enterPIN("1234", in: app) // confirm

        tap(app.buttons["Add a kid"])
        let kidName = app.textFields["Kid's name"]
        tap(kidName)
        kidName.typeText("Kit")
        // The keyboard sometimes hides and comes back here, moving the sheet,
        // and a tap on Add as it moves is lost.
        tapOnceStill(app.buttons["Add"])
        XCTAssertTrue(app.staticTexts["Kit"].waitForExistence(timeout: patient))

        tap(app.buttons["Switch player"])
        tap(app.buttons["Kit"])
        // Kid home, not parent home (which also shows "Kit" and "Switch
        // player"): the "Days played" gauge only kid home has, and no parent controls.
        let gauge = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Days played'")).firstMatch
        XCTAssertTrue(gauge.waitForExistence(timeout: patient), "Expected kid home's days-played gauge")
        XCTAssertFalse(app.buttons["Add a kid"].exists, "Parent home is still showing")
        XCTAssertTrue(app.buttons["Switch player"].exists)
    }

    // 2. A kid answers name, capital and a flag picked from four.
    func testKidPlaysOneCountryAndSeesPoints() {
        let app = launch(seeded: true)
        startQuiz(app)
        answerNameAndCapital(app)

        // It ignores taps for a moment after it appears (it comes up where
        // "Next question" was), so wait like a person would.
        let pickFromFour = app.buttons["Pick it from four instead"]
        XCTAssertTrue(pickFromFour.waitForExistence(timeout: patient))
        Thread.sleep(forTimeInterval: 1)
        tap(pickFromFour)
        let flags = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Flag '"))
        XCTAssertTrue(flags.element(boundBy: 3).waitForExistence(timeout: patient), "Expected four flags")
        XCTAssertEqual(flags.count, 4)
        answer(flags.element(boundBy: 0), in: app)
        tap(app.buttons["Done"])

        // The summary: "+N points" (full for name and capital, plus half or 0 for the flag).
        let points = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "\\+[0-9]+ points")).firstMatch
        XCTAssertTrue(points.waitForExistence(timeout: patient), "Summary should show the points")
        let earned = Int(points.label.dropFirst().prefix { $0.isNumber }) ?? -1
        XCTAssertGreaterThanOrEqual(earned, 20, "Name + capital are 10 points each")
    }

    // Main and nightly only: the map says what to do, then reminds, and
    // answering doesn't move the card.
    func testTheMapSaysWhatToDoAndAnsweringKeepsTheCardStill() {
        let app = launch(seeded: true)
        tap(app.buttons["Kit"])
        tap(app.buttons["Play today's quiz"])
        let start = app.staticTexts["Tap a country with a blue line to start"]
        XCTAssertTrue(start.waitForExistence(timeout: patient))
        let reminder = app.staticTexts["Tap a country with a blue line, or tap \u{201C}Find one for me\u{201D}"]
        XCTAssertTrue(reminder.waitForExistence(timeout: patient), "No reminder after a while")
        tap(app.buttons["Find one for me"])
        XCTAssertTrue(app.staticTexts["Which country is this?"].waitForExistence(timeout: patient))
        XCTAssertTrue(start.waitForNonExistence(timeout: patient))
        XCTAssertTrue(reminder.waitForNonExistence(timeout: patient))

        tap(app.scrollViews.buttons["France"])
        let check = app.buttons["Check my answer"]
        XCTAssertTrue(check.waitForExistence(timeout: patient))
        // The card stands on the bottom of the screen, so growing would push
        // the question up, not the button down.
        let question = app.staticTexts["Which country is this?"]
        let before = [question.frame, check.frame]
        check.tap()
        XCTAssertTrue(app.staticTexts["verdictRight"].waitForExistence(timeout: patient))
        let next = app.buttons["Next question"]
        XCTAssertTrue(next.waitForExistence(timeout: patient))
        Thread.sleep(forTimeInterval: 1) // anything that was going to move has
        for (now, then) in zip([question.frame, next.frame], before) {
            XCTAssertEqual(now.minY, then.minY, accuracy: 2)
            XCTAssertEqual(now.height, then.height, accuracy: 2)
        }
    }

    // Main and nightly only: a parent turns the language question on and it
    // stays on. (The large-text portrait test answers one as the kid.)
    func testAParentTurnsLanguageOnAndItIsSaved() {
        let app = launch(seeded: true)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pat'")).firstMatch)
        enterPIN("1234", in: app)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Quiz queue'")).firstMatch)
        let quiz = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'France test'")).firstMatch
        tap(quiz)
        let language = app.switches["Language"]
        XCTAssertTrue(app.switches["Capital"].waitForExistence(timeout: patient))
        for _ in 0..<4 where !language.isHittable { app.swipeUp() }
        XCTAssertEqual(language.value as? String, "0", "Off until a parent turns it on")
        // The switch itself: tapping the middle of the row doesn't flip it.
        tap(language.switches.firstMatch)
        XCTAssertEqual(language.value as? String, "1")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '5 points each'")).firstMatch
            .waitForExistence(timeout: patient), "Worth 5 unless the parent changes it")
        tap(app.buttons["Save"])
        expect(quiz, toSay: NSPredicate(format: "label CONTAINS 'Name · Capital · Language · Flag'"),
               "The saved quiz should list the language question")
    }

    // Main and nightly only: a parent makes the family's first quiz and the
    // kid is asked about its country.
    func testAParentCreatesAQuizAndTheKidGetsIt() {
        let app = launch(seeded: true, noQuiz: true)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pat'")).firstMatch)
        enterPIN("1234", in: app)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Quiz queue'")).firstMatch)
        tap(app.buttons["Add a quiz"])
        let name = app.textFields.firstMatch
        tap(name)
        name.typeText("Iberia")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose countries'")).firstMatch)
        // The top of the list: CI's iOS hides the search field until a scroll.
        tap(app.buttons["Angola"])
        tap(app.navigationBars["1 chosen"].buttons.firstMatch) // back to the quiz
        tap(app.buttons["Add"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Iberia'")).firstMatch
            .waitForExistence(timeout: patient), "The new quiz should be in the queue")
        tap(app.navigationBars.buttons.firstMatch) // back to parent home
        tap(app.buttons["Switch player"])

        startQuiz(app)
        answer(app.scrollViews.buttons["Angola"], in: app)
        XCTAssertTrue(app.buttons["Angola, the right answer"].waitForExistence(timeout: patient),
                      "The kid should be asked about the new quiz's country")
    }

    // Nightly only (not in the PR smoke list): VoiceOver reaches the quiz's
    // countries on the map, and a country still to find is "Country n of m",
    // never its name.
    func testQuizMapCountriesAreNumberedElementsYouCanActivate() {
        let app = launch(seeded: true, twoCountries: true)
        tap(app.buttons["Kit"])
        tap(app.buttons["Play today's quiz"])

        let map = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'World map, 2 countries to find'")).firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: patient), "The map says how much is left")
        XCTAssertTrue((map.value as? String)?.contains("in view") == true,
                      "Value was \(String(describing: map.value))")

        let first = app.buttons["Country 1 of 2"]
        XCTAssertTrue(first.waitForExistence(timeout: patient), "A to-do country is a numbered element")
        XCTAssertTrue(app.buttons["Country 2 of 2"].exists)
        XCTAssertGreaterThanOrEqual(first.frame.width, 44)

        first.tap() // activating it asks its question, like tapping the map
        XCTAssertTrue(app.buttons["Pick an answer"].waitForExistence(timeout: patient))
    }

    // Main and nightly only: a wrong pick far away moves the map to show it,
    // and Next goes back to exactly the same view.
    func testAFarWrongPickMovesTheMapUntilNext() {
        let app = launch(seeded: true)
        startQuiz(app)
        let map = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'World map'")).firstMatch
        XCTAssertTrue(app.buttons["Pick an answer"].waitForExistence(timeout: patient))
        let zoom = map.value as? String
        XCTAssertTrue(zoom?.hasPrefix("Zoomed in") == true, "Looking at France: \(zoom ?? "nothing")")

        // One of the four is always far away: the one that isn't near France.
        let near: Set = ["France", "Andorra", "Austria", "Belgium", "Germany", "Ireland", "Italy", "Liechtenstein",
                         "Luxembourg", "Monaco", "Netherlands", "Portugal", "San Marino", "Slovenia", "Spain",
                         "Switzerland", "United Kingdom"]
        let names = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Read ' AND label != 'Read the question'"))
            .allElementsBoundByIndex.map { String($0.label.dropFirst("Read ".count)) }
        let far = names.filter { !near.contains($0) }
        XCTAssertEqual(far.count, 1, "One far-away answer among \(names)")
        guard let pick = far.first else { return }
        answer(app.scrollViews.buttons[pick], in: app)

        expect(map, toSay: NSPredicate(format: "value != %@", zoom ?? ""), "The map should move to show \(pick)")
        tap(app.buttons["Next question"])
        expect(map, toSay: NSPredicate(format: "value == %@", zoom ?? ""), "Next should go back to the same view")
    }

    // Main and nightly only: a name got wrong can be tried again on its own,
    // and the end screen then counts the whole quiz.
    func testTryTheMissedOnesAsksOnlyThoseAndShowsTheWholeQuiz() {
        let app = launch(seeded: true)
        startQuiz(app)
        let names = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Read ' AND label != 'Read the question' AND label != 'Read France'"))
        XCTAssertTrue(names.firstMatch.waitForExistence(timeout: patient))
        answer(app.scrollViews.buttons[String(names.firstMatch.label.dropFirst("Read ".count))], in: app)
        tap(app.buttons["Next question"])
        answer(app.buttons["Paris"], in: app)
        tap(app.buttons["Next question"])
        pickAFlagFromFour(app)
        // The first of four is right only some of the time.
        let flagRight = app.staticTexts["verdictRight"].exists
        tap(app.buttons["Done"])

        let tryMissed = app.buttons["Try the missed ones"]
        tap(tryMissed)
        tap(app.buttons["Find one for me"])
        answer(app.scrollViews.buttons["France"], in: app)
        var allRight = true
        if !flagRight {
            // The flag next: the capital was right, so it isn't asked.
            tap(app.buttons["Next question"])
            XCTAssertTrue(app.buttons["Pick it from four instead"].waitForExistence(timeout: patient))
            XCTAssertFalse(app.buttons["Paris"].exists)
            pickAFlagFromFour(app)
            allRight = app.staticTexts["verdictRight"].exists
        }
        XCTAssertFalse(app.buttons["Next question"].exists, "Something else is asked")
        tap(app.buttons["Done"])

        let tally = allRight ? "3 right" : "2 right \u{00B7} 1 to learn"
        XCTAssertTrue(app.staticTexts[tally].waitForExistence(timeout: patient), "Not the whole quiz's tally")
        XCTAssertEqual(tryMissed.exists, !allRight)
    }

    private func expect(_ element: XCUIElement, toSay value: NSPredicate, _ message: String,
                        file: StaticString = #filePath, line: UInt = #line) {
        let said = XCTNSPredicateExpectation(predicate: value, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [said], timeout: patient), .completed,
                       "\(message); it says \(element.value ?? "nothing")", file: file, line: line)
    }

    // In the PR smoke set. At large text kid home's top bar is compact in
    // portrait and full in landscape. A turn that switches it must not close
    // the quiz over it, or lose the question and the answer picked so far.
    func testQuizStaysOpenWhenTheIPadTurns() {
        // Points and a long title: too wide for portrait by a good margin.
        let app = launch(seeded: true, rewards: true, longTitle: true, textSize: "XXXL")
        tap(app.buttons["Kit"])
        let board = app.buttons["boardButton"]
        XCTAssertTrue(board.waitForExistence(timeout: patient))
        assertTopBarSwitches(app)

        tap(app.buttons["Play today's quiz"])
        tap(app.buttons["Find one for me"])
        let question = app.staticTexts["Which country is this?"]
        let choice = app.scrollViews.buttons["France"]
        tap(choice)
        XCTAssertTrue(app.buttons["Check my answer"].waitForExistence(timeout: patient))
        turnBothWays(app, showing: question)
        XCTAssertTrue(choice.isSelected, "The answer picked before the turn is still picked")
        XCTAssertTrue(app.buttons["Check my answer"].isEnabled)
        app.buttons["Check my answer"].tap()

        // Its result card stays too.
        let verdict = app.buttons["France, the right answer"]
        XCTAssertTrue(verdict.waitForExistence(timeout: patient))
        turnBothWays(app, showing: verdict)
        XCTAssertTrue(app.buttons["Next question"].exists)

        // With the words it had during the quiz ("Keep going" and the title).
        tap(app.buttons["Stop the quiz"])
        tap(app.buttons["Stop for now"])
        XCTAssertTrue(app.buttons["Keep going with today's quiz"].waitForExistence(timeout: patient))
        assertTopBarSwitches(app)
    }

    /// Kid home's top bar is compact in portrait and full in landscape.
    /// Without that, turning over it would prove nothing.
    private func assertTopBarSwitches(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let board = app.buttons["boardButton"]
        let compact = board.frame.width
        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date.now.addingTimeInterval(patient)
        while board.frame.width <= compact + 20, Date.now < deadline {}
        XCTAssertGreaterThan(board.frame.width, compact + 20, "The top bar should be full in landscape",
                             file: file, line: line)
        turnBothWays(app, showing: board, file: file, line: line)
    }

    // Main and nightly only: starting a quiz changes kid home's button to
    // "Keep going" and the quiz's title. When that makes the top bar switch
    // to compact, the quiz that was just opened must stay open.
    func testQuizWithALongTitleStaysOpen() {
        let app = launch(seeded: true, longTitle: true, textSize: "L")
        tap(app.buttons["Kit"])
        let board = app.buttons["boardButton"]
        XCTAssertTrue(board.waitForExistence(timeout: patient))
        let full = board.frame.width
        tap(app.buttons["Play today's quiz"])
        tap(app.buttons["Find one for me"])
        XCTAssertTrue(app.staticTexts["Which country is this?"].waitForExistence(timeout: patient))

        // Without the switch this test would prove nothing.
        tap(app.buttons["Stop the quiz"])
        tap(app.buttons["Stop for now"])
        XCTAssertTrue(app.buttons["Keep going with today's quiz"].waitForExistence(timeout: patient))
        XCTAssertLessThan(board.frame.width, full - 20, "The top bar should have become compact")
    }

    // 3 and 4. The freehand pad and its colour hint: "Check my flag" is
    // visible and tappable; the hint asks first (it costs a quarter of the
    // points), marks the flag's colours, and neither leaving the pad nor
    // picking the country again takes it back (its cost, and the parent
    // stats' record).
    func testFreehandPadColourHintStaysAndTheCheckButtonWorks() {
        // VoiceOver on, so France on the quiz's map can be picked again.
        let app = launch(seeded: true, voiceOver: true)
        startQuiz(app)
        answerNameAndCapital(app)
        tap(app.buttons["Start drawing"])

        // Layout, before the hint: its cost note makes the tools tallest.
        let canvas = app.otherElements["Drawing canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: patient), "Pad: no drawing canvas")
        draw(on: canvas)
        let check = app.buttons["Check my flag"]
        XCTAssertTrue(check.waitForExistence(timeout: patient), "Pad: no check button after drawing")
        XCTAssertTrue(check.isHittable, "Pad: the button must be on screen, not clipped by the card")
        // isHittable only needs the centre on screen: the whole button must be
        // inside the window and clear of the canvas.
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(check.frame), "Pad: button \(check.frame) is clipped by the window \(window)")
        XCTAssertFalse(check.frame.intersects(canvas.frame), "Pad: button overlaps the drawing canvas")
        XCTAssertTrue(check.isEnabled, "Pad: the check button is disabled")
        // Empty again, so leaving the pad asks nothing.
        tap(app.buttons["Undo"])

        tap(app.buttons["Show colours"])
        // The confirmation, not the tool: the tool's button is the first match.
        let confirm = app.sheets.buttons["Show colours"].exists
            ? app.sheets.buttons["Show colours"] : app.buttons.matching(identifier: "Show colours").element(boundBy: 1)
        tap(confirm)
        let shown = app.buttons["Colours shown"]
        XCTAssertTrue(shown.waitForExistence(timeout: patient), "Hint: not shown after confirming")
        XCTAssertFalse(shown.isEnabled, "Hint: it can't be bought twice")
        XCTAssertTrue(app.buttons["red, in the flag"].exists, "Hint: France's red isn't marked")
        XCTAssertTrue(app.buttons["green"].exists, "Hint: green isn't in France's flag")

        // Back and in again: still shown.
        tap(app.buttons["Back"].firstMatch)
        tap(app.buttons["Start drawing"])
        XCTAssertTrue(shown.waitForExistence(timeout: patient), "After Back: the hint was forgotten")
        XCTAssertFalse(app.buttons["Show colours"].exists, "After Back: the hint is for sale again")
        tap(app.buttons["Back"].firstMatch)

        // Picked again on the quiz's map (not the home map under it), which
        // asks its flag question afresh.
        XCTAssertTrue(app.buttons["Start drawing"].waitForExistence(timeout: patient), "Back didn't reach the card")
        let onMap = app.buttons.matching(identifier: "France").allElementsBoundByIndex.first { $0.isHittable }
        guard let onMap else { return XCTFail("France isn't on the quiz's map") }
        onMap.tap()
        tap(app.buttons["Start drawing"])
        XCTAssertTrue(shown.waitForExistence(timeout: patient), "Picked again: the hint was forgotten")
        XCTAssertFalse(app.buttons["Show colours"].exists, "Picked again: the hint is for sale again")

        // Checking returns to the card, with a verdict and a way on.
        draw(on: canvas)
        tap(check)
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: patient), "Check: no way on from the verdict")
        XCTAssertFalse(check.exists, "Check: the pad is still up")
    }

    /// One stroke across the drawing pad.
    func draw(on canvas: XCUIElement) {
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
    }

    // 5. The rewards shop: spend points on what you can afford, not on
    // what you can't; then a parent sees it waiting and hands it over.
    func testKidSpendsPointsInTheRewardsShop() {
        let app = launch(seeded: true, rewards: true)
        tap(app.buttons["Kit"])
        tap(app.buttons["Rewards shop, 20 points to spend"])

        let trip = app.buttons["Trip, 500 points, 480 more to go"]
        XCTAssertTrue(trip.waitForExistence(timeout: patient))
        XCTAssertFalse(trip.isEnabled, "Can't buy what you can't afford")

        tap(app.buttons["Sticker, 15 points"])
        tap(app.buttons["Yes, get it!"])
        XCTAssertTrue(app.staticTexts["You got Sticker!"].waitForExistence(timeout: patient))
        tap(app.buttons["Yay!"])

        XCTAssertTrue(app.staticTexts["Waiting for a grown-up"].waitForExistence(timeout: patient))
        let again = app.buttons["Sticker, 15 points, 10 more to go"]
        XCTAssertTrue(again.waitForExistence(timeout: patient))
        XCTAssertFalse(again.isEnabled, "5 points left: not enough for another")
        tap(app.buttons["Done"])
        XCTAssertTrue(app.buttons["Rewards shop, 5 points to spend"].waitForExistence(timeout: patient))

        // Parent side: it's waiting, and Given clears it.
        tap(app.buttons["Switch player"])
        // The confirmation: a popover on iPad (an action sheet elsewhere).
        let confirm = app.popovers.buttons["Switch player"]
        tap(confirm.waitForExistence(timeout: 5) ? confirm : app.sheets.buttons["Switch player"])
        tap(app.buttons["Pat, grown-up, needs PIN"])
        enterPIN("1234", in: app)
        tap(app.buttons["Rewards"])
        tap(app.buttons["Kit's Sticker given"])
        XCTAssertTrue(app.staticTexts["Nothing to hand out right now."].waitForExistence(timeout: patient))
        XCTAssertTrue(app.staticTexts["Given \(Date.now.formatted(date: .abbreviated, time: .omitted))"]
            .waitForExistence(timeout: patient), "It moves to History as given")
    }

    /// The personal board (§3.6) opens from the kid's avatar and shows only
    /// their own points, with friendly words where there's nothing yet.
    /// In the PR smoke set: about 15 s.
    func testKidOpensTheirPersonalBoard() {
        let app = launch(seeded: true, rewards: true)
        tap(app.buttons["Kit"])
        tap(app.buttons["boardButton"])
        let board = app.descendants(matching: .any)["personalBoard"]
        XCTAssertTrue(board.waitForExistence(timeout: patient))
        let points = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'My points: 20 points ever'")).firstMatch
        XCTAssertTrue(points.waitForExistence(timeout: patient), "Lifetime points, read as one tile")
        XCTAssertTrue(app.descendants(matching: .any)["My best countries. Play a quiz to fill your map!"]
            .exists, "One answer isn't enough to rank a country")
        XCTAssertFalse(app.descendants(matching: .any)["versusTile"].exists,
                       "No grown-up played, so no kid vs. grown-ups tile (§3.8)")
        tap(app.buttons["boardDone"])
        XCTAssertTrue(app.buttons["Rewards shop, 20 points to spend"].waitForExistence(timeout: patient))
    }

    /// Kid vs. grown-ups (§3.8): once a grown-up has played a quiz the kid
    /// played, the board shows both first tries, read as one tile. Main and
    /// nightly only (the PR set checks the tile stays hidden).
    func testKidSeesBeatingAGrownUpOnTheirBoard() {
        let app = launch(seeded: true, rewards: true, versus: true)
        tap(app.buttons["Kit"])
        tap(app.buttons["boardButton"])
        let tile = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Me vs. grown-ups. France test. You beat Pat!'"))
            .firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: patient), "The tile, with the headline first")
        XCTAssertTrue(tile.label.contains("You: 20 points"), tile.label)
        XCTAssertTrue(tile.label.contains("You've beaten a grown-up on 1 quiz!"), tile.label)
    }

    // A parent opens a kid's page, looks at a country, then archives the kid.
    func testParentOpensAKidsStatsAndArchivesThem() {
        let app = launch(seeded: true, stats: true)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pat'")).firstMatch)
        enterPIN("1234", in: app)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Kit'")).firstMatch)

        // It opens on the region Kit answered in last.
        let place = app.buttons["statsPlace"]
        XCTAssertTrue(place.waitForExistence(timeout: patient))
        XCTAssertTrue(place.label.contains("Balkans"), place.label)
        let list = app.collectionViews["kidStats"]
        let question = list.buttons.matching(NSPredicate(format: "label CONTAINS 'Montenegro'")).firstMatch
        for _ in 0..<6 where !question.isHittable { list.swipeUp() }
        turnBothWays(app, showing: list)
        // The row may have moved either way: back to the top, then down again.
        for _ in 0..<6 where !question.isHittable { list.swipeDown() }
        for _ in 0..<6 where !question.isHittable { list.swipeUp() }
        tap(question)
        XCTAssertTrue(app.navigationBars["Montenegro"].waitForExistence(timeout: patient))
        turnBothWays(app, showing: app.collectionViews["countryStats"])
        app.navigationBars.buttons.firstMatch.tap()
        turnBothWays(app, showing: list)

        let archive = list.buttons["Archive Kit"]
        for _ in 0..<15 where !archive.isHittable { list.swipeUp() }
        tap(archive)
        tap(app.buttons["Archive"])
        // Any case: a build with an older Xcode (CI's) shows section headings
        // in capitals. Restore is the button only an archived kid has.
        let archived = app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Archived'")).firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: patient), "No Archived section")
        XCTAssertTrue(app.buttons["Restore"].waitForExistence(timeout: patient), "Kit isn't listed as archived")
    }

    // Main and nightly only, with the next two: at the largest text size the
    // question card's buttons are in view on every kind of question, long
    // names included, and so is the verdict after an answer.
    func testQuizButtonStaysInViewAtTheLargestTextInLandscape() {
        let app = startLongNamesQuiz(.landscapeLeft, twoCountries: true)
        for _ in ["name", "capital", "language"] { answerCheckingTheCard(app) }

        // The flag, drawn.
        assertInView(app.buttons["Start drawing"], in: app)
        tap(app.buttons["Start drawing"])
        let canvas = app.otherElements["Drawing canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: patient))
        draw(on: canvas)
        tap(app.buttons["Check my flag"])
        assertVerdictIsAbove(app.buttons["Done"], in: app)
        assertRightFlagIsAbove(app.buttons["Done"], in: app)
        app.buttons["Done"].tap()

        // The second country has less room: the key to the results is on
        // screen now, under the top bar.
        tap(app.buttons["Find one for me"])
        for _ in ["name", "capital", "language"] { answerCheckingTheCard(app) }
        pickAFlagFromFour(app)
        app.buttons["Done"].tap()
        assertEndScreenButtonsInView(app)
    }

    // Also the kid's side of the language question, asked after the capital.
    func testQuizButtonStaysInViewAtTheLargestTextInPortrait() {
        let app = startLongNamesQuiz(.portrait)
        for _ in ["name", "capital"] { answerCheckingTheCard(app) }

        XCTAssertTrue(app.staticTexts["Which language do lots of people speak in the Democratic Republic of the Congo?"]
            .waitForExistence(timeout: patient), "The language question comes after the capital")
        XCTAssertTrue(app.buttons["Read the question"].exists)
        XCTAssertTrue(app.buttons["Read French"].exists, "Every answer can be read aloud")
        answerCheckingTheCard(app, picking: "French", thenNext: false)
        // "The right answer", or "a right answer" when Lingala or Swahili,
        // also spoken there, is on a button too: which ones are varies.
        let right = NSPredicate(format: "label BEGINSWITH 'French, ' AND label ENDSWITH 'right answer'")
        XCTAssertTrue(app.buttons.matching(right).firstMatch.waitForExistence(timeout: patient), "French is right")
        tap(app.buttons["Next question"])
        pickAFlagFromFour(app)
        app.buttons["Done"].tap()
        assertEndScreenButtonsInView(app)
    }

    // A card that fits in portrait is too tall for landscape: after a turn it
    // has to shrink, and show the verdict again.
    func testQuizButtonStaysInViewWhenTheIPadTurnsAfterAnAnswer() {
        let app = startLongNamesQuiz(.portrait)
        for _ in ["name", "capital", "language"] {
            answerCheckingTheCard(app, thenNext: false)
            let next = app.buttons["Next question"]
            for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
                turn(app, to: orientation)
                assertInView(app.buttons["Stop the quiz"], in: app)
                assertVerdictIsAbove(next, in: app)
            }
            next.tap()
        }
    }

    /// The flag question, picked from four. It ignores taps for a moment at first.
    private func pickAFlagFromFour(_ app: XCUIApplication) {
        let pickFromFour = app.buttons["Pick it from four instead"]
        assertInView(pickFromFour, in: app)
        assertInView(app.buttons["Start drawing"], in: app)
        Thread.sleep(forTimeInterval: 1)
        pickFromFour.tap()
        assertInView(app.buttons["Pick an answer"], in: app)
        tap(app.buttons["Flag 1"])
        tap(app.buttons["Check my answer"])
        assertVerdictIsAbove(app.buttons["Done"], in: app)
        assertRightFlagIsAbove(app.buttons["Done"], in: app)
    }

    /// Its own launch: the largest text size, and a quiz with long names.
    private func startLongNamesQuiz(_ orientation: UIDeviceOrientation, twoCountries: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestSeed", "-uiTestLongNames",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        if twoCountries { app.launchArguments.append("-uiTestTwoCountries") }
        app.launch()
        tap(app.buttons["Kit"])
        XCTAssertTrue(app.buttons["boardButton"].waitForExistence(timeout: patient))
        turn(app, to: orientation)
        tap(app.buttons["Play today's quiz"])
        tap(app.buttons["Find one for me"])
        return app
    }

    private func turn(_ app: XCUIApplication, to orientation: UIDeviceOrientation,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCUIDevice.shared.orientation = orientation
        let deadline = Date.now.addingTimeInterval(patient)
        var turned = false
        while !turned, Date.now < deadline {
            let window = app.windows.firstMatch.frame
            turned = (window.width > window.height) == orientation.isLandscape
        }
        XCTAssertTrue(turned, "The iPad didn't turn", file: file, line: line)
    }

    /// Answers a question in words with `picking`, or else its first answer,
    /// right or wrong.
    private func answerCheckingTheCard(_ app: XCUIApplication, picking: String? = nil, thenNext: Bool = true) {
        assertInView(app.buttons["Pick an answer"], in: app)
        let answers = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Read ' AND label != 'Read the question'"))
        let pick = picking ?? String(answers.element(boundBy: 0).label.dropFirst("Read ".count))
        tap(app.scrollViews.buttons[pick])
        let check = app.buttons["Check my answer"]
        assertInView(check, in: app)
        check.tap()
        let next = app.buttons["Next question"]
        assertVerdictIsAbove(next, in: app)
        if thenNext { next.tap() }
    }

    private func assertInView(_ button: XCUIElement, in app: XCUIApplication,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: patient), "Missing: \(button)", file: file, line: line)
        // The card may still be sliding in or growing.
        let deadline = Date.now.addingTimeInterval(5)
        let window = app.windows.firstMatch.frame
        while !window.contains(button.frame), Date.now < deadline {}
        XCTAssertTrue(window.contains(button.frame), "\(button.frame) isn't inside \(window)", file: file, line: line)
        XCTAssertTrue(button.isHittable, file: file, line: line)
    }

    /// The button is in view, and the whole verdict can be read above it,
    /// without scrolling.
    private func assertVerdictIsAbove(_ button: XCUIElement, in app: XCUIApplication,
                                      file: StaticString = #filePath, line: UInt = #line) {
        assertInView(button, in: app, file: file, line: line)
        let verdict = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'verdict'"))
        assertOneInTheScrollingPart(verdict, "verdict", in: app, file: file, line: line)
    }

    /// The flag that was asked for is in view too: in the answers or beside
    /// the drawing, or by the verdict when those have scrolled away.
    private func assertRightFlagIsAbove(_ button: XCUIElement, in app: XCUIApplication,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let flags = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS 'the right answer' OR label BEGINSWITH 'The right flag' OR label BEGINSWITH 'The flag of'"))
        // A flag picked right needs no second look.
        let right = app.staticTexts["verdictRight"]
        if !right.exists { assertOneInTheScrollingPart(flags, "right flag", in: app, file: file, line: line) }
    }

    /// One of these is wholly inside the card's scrolling part, once the card
    /// has stopped growing and has moved down.
    private func assertOneInTheScrollingPart(_ query: XCUIElementQuery, _ what: String, in app: XCUIApplication,
                                             file: StaticString, line: UInt) {
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout: patient), "No \(what)", file: file, line: line)
        let part = app.scrollViews.containing(.button, identifier: "Read the question").firstMatch
        let deadline = Date.now.addingTimeInterval(5)
        var seen = false
        var frames: [CGRect] = []
        while !seen, Date.now < deadline {
            let room = part.frame.insetBy(dx: 0, dy: -1)
            frames = query.allElementsBoundByIndex.map(\.frame)
            seen = frames.contains { room.contains($0) }
        }
        XCTAssertTrue(seen, "The \(what) \(frames) isn't all inside \(part.frame)", file: file, line: line)
    }

    private func assertEndScreenButtonsInView(_ app: XCUIApplication,
                                              file: StaticString = #filePath, line: UInt = #line) {
        assertInView(app.buttons["See my map"], in: app, file: file, line: line)
        assertInView(app.buttons["Done"], in: app, file: file, line: line)
    }
}
