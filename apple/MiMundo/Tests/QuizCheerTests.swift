import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// What a kid reads and hears on a quiz (UX review D1, D4, D11): the cheer
/// and fact after a right answer, what a flag can still earn, and what to do
/// on the map.
@MainActor
final class QuizCheerTests: XCTestCase {
    private var atlas: Atlas!
    private var france: AtlasCountry!

    override func setUp() async throws {
        atlas = try await TestSupport.atlas()
        france = try country("FRA")
    }

    private func country(_ id: String) throws -> AtlasCountry {
        try XCTUnwrap(atlas.countries.first { $0.meta.id == id })
    }

    private func question(_ kind: QuestionKind, correct: String = "right", about: AtlasCountry? = nil,
                          picked: String? = nil) -> QuizPlayView.ActiveQuestion {
        var asked = QuizPlayView.ActiveQuestion(
            target: (about ?? france).id, kind: kind, correct: correct, right: [correct],
            choices: [correct, "ESP", "PHL"], countryIDs: [:], names: ["ESP": "Spain", "PHL": "Philippines"],
            namesInSentence: ["ESP": "Spain", "PHL": "the Philippines"], flags: [:],
            askedAt: TestSupport.morning, leading: false)
        asked.picked = picked
        return asked
    }

    private func drawn(_ credit: DrawCredit, about: AtlasCountry? = nil) -> QuizPlayView.ActiveQuestion {
        var asked = question(.flag, correct: "FRA", about: about, picked: "freehand:50%")
        let grade = FreehandGrade(scorePercent: 50, missingColours: [], extraColours: [], wrongCells: [],
                                  correct: credit == .full, credit: credit)
        asked.freehand = FreehandResult(sketch: FlagSketch(), grade: grade)
        return asked
    }

    // MARK: The cheer

    func testTheNextCheerIsAKnownOneAndNeverTheLast() {
        XCTAssertGreaterThan(Cheer.openers.count, 1)
        var last: String?
        for _ in 0..<200 {
            let next = Cheer.next(after: last)
            XCTAssertTrue(Cheer.openers.contains(next), next)
            XCTAssertNotEqual(next, last)
            last = next
        }
    }

    // MARK: The fact

    func testEachKindOfQuestionHasItsFact() {
        XCTAssertEqual(Cheer.fact(question(.name), country: france), "That's France.")
        XCTAssertEqual(Cheer.fact(question(.capital, correct: "Paris"), country: france),
                       "Paris is the capital of France.")
        var language = question(.language, correct: "French")
        language.languages = ["Arabic", "French"]
        XCTAssertEqual(Cheer.fact(language, country: france), "Lots of people speak Arabic and French there.")
        XCTAssertEqual(Cheer.fact(question(.flag), country: france), "That's the flag of France.")
        XCTAssertEqual(Cheer.fact(drawn(.full), country: france), "You drew the flag of France!")
    }

    func testACountryWithSeveralCapitalsHasACapital() throws {
        XCTAssertEqual(Cheer.fact(question(.capital, correct: "Pretoria"), country: try country("ZAF")),
                       "Pretoria is a capital of South Africa.")
    }

    func testFactsSayTheNetherlands() throws {
        let netherlands = try country("NLD")
        XCTAssertEqual(Cheer.fact(question(.name), country: netherlands), "That's the Netherlands.")
        XCTAssertEqual(Cheer.fact(question(.capital, correct: "Amsterdam"), country: netherlands),
                       "Amsterdam is the capital of the Netherlands.")
        XCTAssertEqual(Cheer.fact(question(.flag), country: netherlands), "That's the flag of the Netherlands.")
        XCTAssertEqual(Cheer.fact(drawn(.full), country: netherlands), "You drew the flag of the Netherlands!")
    }

    func testWashingtonDCKeepsOneFullStop() throws {
        let usa = try country("USA")
        var asked = question(.capital, correct: "Washington, D.C.", about: usa, picked: "Washington, D.C.")
        asked.cheer = "Super!"
        asked.earned = 10
        let fact = Cheer.fact(asked, country: usa)
        XCTAssertTrue(fact.hasPrefix("Washington, D.C. is the capital of "), fact)
        XCTAssertTrue(fact.hasSuffix("."), fact)
        XCTAssertFalse(fact.contains(".."), fact)
        XCTAssertFalse(QuestionCard.verdictText(asked, country: usa).contains(".."))
        asked.picked = "ESP"
        XCTAssertEqual(QuestionCard.verdictText(asked, country: usa), "Good try! It's Washington, D.C.")
    }

    // MARK: The verdict

    func testARightAnswerIsCheeredToldTheFactAndThePoints() {
        var asked = question(.name, picked: "right")
        asked.cheer = "Super!"
        for (earned, words) in [(10, " 10 points."), (1, " 1 point."), (0, "")] {
            asked.earned = earned
            XCTAssertEqual(QuestionCard.verdictText(asked, country: france), "Super! That's France." + words)
        }
    }

    func testAWrongAnswerIsWordedAsBefore() {
        func verdict(_ asked: QuizPlayView.ActiveQuestion) -> String {
            QuestionCard.verdictText(asked, country: france)
        }
        XCTAssertEqual(verdict(question(.name, picked: "ESP")), "Good try! It's France.")
        XCTAssertEqual(verdict(question(.capital, correct: "Paris", picked: "ESP")), "Good try! It's Paris.")
        var language = question(.language, correct: "French", picked: "ESP")
        language.languages = ["French"]
        XCTAssertEqual(verdict(language), "Good try! Lots of people speak French there.")
        XCTAssertEqual(verdict(question(.flag, picked: "ESP")), "Good try! That's the flag of Spain.")
        XCTAssertEqual(verdict(drawn(.none)),
                       "Good try! Some parts are different. Here's the flag of France.")
    }

    func testSoCloseIsWordedAsBefore() {
        var mirrored = drawn(.mirrored)
        var colours = drawn(.colours)
        XCTAssertEqual(QuestionCard.verdictText(mirrored, country: france),
                       "So close: it's a mirror image! Here's the flag of France.")
        mirrored.earned = 11
        colours.earned = 7
        XCTAssertEqual(QuestionCard.verdictText(mirrored, country: france),
                       "So close: it's a mirror image! +11. Here's the flag of France.")
        XCTAssertEqual(QuestionCard.verdictText(colours, country: france),
                       "All the right colours! +7. Here's how they go on the flag of France.")
    }

    func testRoomIsMeasuredForOneRightAndOneWrongVerdict() {
        let possible = QuestionCard.possibleVerdicts(question(.name))
        XCTAssertEqual(possible.map(\.isRight), [true, false])
        XCTAssertEqual(possible.last?.picked, "PHL", "the longest name")
        var choices = question(.flag)
        choices.flagMode = .choices
        XCTAssertEqual(QuestionCard.possibleVerdicts(choices).map(\.isRight), [true, false])
        XCTAssertTrue(QuestionCard.possibleVerdicts(question(.flag)).isEmpty, "a drawing")
    }

    // MARK: What a flag can still earn

    private struct Worth {
        let attempt: Int
        let draw: Int
        let drawWithColours: Int
        let pick: Int
        let pickWithColours: Int
    }

    private let fifteen: [Worth] = [
        Worth(attempt: 1, draw: 15, drawWithColours: 11, pick: 7, pickWithColours: 5),
        Worth(attempt: 2, draw: 11, drawWithColours: 8, pick: 5, pickWithColours: 4),
        Worth(attempt: 3, draw: 7, drawWithColours: 5, pick: 3, pickWithColours: 2),
        Worth(attempt: 4, draw: 0, drawWithColours: 0, pick: 0, pickWithColours: 0),
    ]

    func testAFifteenPointFlagOnEachTry() {
        for worth in fifteen {
            let plain = FlagPoints(base: 15, attempt: worth.attempt, colourHint: false)
            XCTAssertEqual([plain.draw, plain.drawWithColours, plain.pick],
                           [worth.draw, worth.drawWithColours, worth.pick], "try \(worth.attempt)")
            let hinted = FlagPoints(base: 15, attempt: worth.attempt, colourHint: true)
            XCTAssertEqual([hinted.draw, hinted.drawWithColours, hinted.pick],
                           [worth.drawWithColours, worth.drawWithColours, worth.pickWithColours],
                           "try \(worth.attempt), colours shown")
        }
    }

    /// The buttons promise what a right answer is really paid.
    func testTheButtonsMatchWhatIsPaid() throws {
        for worth in fifteen {
            let family = try Family()
            let ids = ["FRA", "ESP", "ITA", "DEU"]
            let quiz = family.addQuiz("Flags", ids, flag: true)
            quiz.flagPoints = 15
            var attempt = try sitting(quiz, family)
            for _ in 1..<worth.attempt {
                QuizPlay.finish(attempt, in: family.context)
                attempt = try sitting(quiz, family)
            }
            XCTAssertEqual(attempt.number, worth.attempt)
            func paid(_ id: String, pick: Bool, hint: Bool) throws -> Int {
                let answer = QuizPlay.record(id, correctAnswer: id, kind: .flag, country: try country(id),
                                             chosenCountry: nil, choices: [], multipleChoice: pick,
                                             isCorrect: true, colourHint: hint, quiz: quiz, attempt: attempt,
                                             askedAt: nil, in: family.context, now: TestSupport.morning)
                return try XCTUnwrap(answer).pointsAwarded
            }
            let plain = FlagPoints(base: 15, attempt: worth.attempt, colourHint: false)
            let hinted = FlagPoints(base: 15, attempt: worth.attempt, colourHint: true)
            XCTAssertEqual(try paid("FRA", pick: false, hint: false), plain.draw, "try \(worth.attempt)")
            XCTAssertEqual(try paid("ESP", pick: false, hint: true), plain.drawWithColours, "try \(worth.attempt)")
            XCTAssertEqual(try paid("ITA", pick: true, hint: false), plain.pick, "try \(worth.attempt)")
            XCTAssertEqual(try paid("DEU", pick: true, hint: true), hinted.pick, "try \(worth.attempt)")
        }
    }

    private func sitting(_ quiz: QuizSet, _ family: Family) throws -> QuizAttempt {
        try XCTUnwrap(QuizPlay.begin(quiz, targets: QuizTarget.all(for: quiz, in: atlas), for: family.kid,
                                     in: family.context, now: TestSupport.morning))
    }

    func testTheFlagWordsBeforeAndAfterTheColours() {
        let plain = FlagPoints(base: 15, attempt: 1, colourHint: false)
        XCTAssertEqual(plain.drawWords, "up to 15 points")
        XCTAssertEqual(plain.pickWords, "7 points")
        XCTAssertEqual(plain.hintNote, "then up to 11 points")
        XCTAssertEqual(plain.hintQuestion, "This flag will then be worth up to 11 points, not 15.")
        let hinted = FlagPoints(base: 15, attempt: 1, colourHint: true)
        XCTAssertEqual(hinted.drawWords, "up to 11 points")
        XCTAssertEqual(hinted.pickWords, "5 points")
        XCTAssertEqual(hinted.hintNote, "costs no points")
    }

    func testOnePointIsSingularAndItsColoursAreFree() {
        let one = FlagPoints(base: 1, attempt: 1, colourHint: false)
        XCTAssertEqual(one.drawWords, "up to 1 point")
        XCTAssertEqual(one.pickWords, "1 point")
        XCTAssertEqual(one.hintNote, "costs no points")
        XCTAssertEqual(one.hintQuestion, "It doesn't cost any points.")
    }

    func testNothingToEarnSaysNothingAndTheColoursAreFree() {
        for points in [FlagPoints(base: 15, attempt: 4, colourHint: false),
                       FlagPoints(base: 0, attempt: 1, colourHint: false)] {
            XCTAssertNil(points.drawWords)
            XCTAssertNil(points.pickWords)
            XCTAssertEqual(points.hintNote, "costs no points")
            XCTAssertEqual(points.hintQuestion, "It doesn't cost any points.")
        }
    }

    // MARK: What to do, and no fractions

    func testThePromptsOnTheMap() {
        XCTAssertEqual(QuizPrompts.start, "Tap a country with a blue line to start")
        XCTAssertEqual(QuizPrompts.reminder,
                       "Tap a country with a blue line, or tap \u{201C}Find one for me\u{201D}")
    }

    func testNothingAKidReadsHasAFraction() {
        var words: [String] = Cheer.openers
        words += [QuizPrompts.start, QuizPrompts.reminder, QuizWorth.justForFun]
        for attempt in 1...5 {
            words += [QuizWorth.note(forAttempt: attempt), QuizWorth.spoken(forAttempt: attempt)]
            for hint in [false, true] {
                let flag = FlagPoints(base: 15, attempt: attempt, colourHint: hint)
                words += [flag.drawWords, flag.pickWords].compactMap { $0 }
                words += [flag.hintNote, flag.hintQuestion]
            }
        }
        for line in words {
            for fraction in ["¼", "½", "¾", "quarter"] {
                XCTAssertFalse(line.localizedCaseInsensitiveContains(fraction), line)
            }
        }
    }
}
