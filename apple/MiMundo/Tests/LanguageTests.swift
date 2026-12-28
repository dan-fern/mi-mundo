import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// The language question's app side: the quiz's switch, what's asked, and
/// recording an answer when more than one button is right. Which languages
/// are offered is tested in core/src/choices.rs; this checks it against the
/// real country cards.
@MainActor
final class LanguageTests: XCTestCase {
    private var family: Family!
    private var atlas: Atlas!
    private var chad: AtlasCountry!

    override func setUp() async throws {
        atlas = try await TestSupport.atlas()
        chad = try XCTUnwrap(atlas.countries.first { $0.meta.id == "TCD" })
    }

    /// A new family with one quiz asking only Chad's language, worth 100.
    private func freshQuiz() throws -> QuizSet {
        family = try Family()
        let quiz = family.addQuiz("Chad", ["TCD"])
        quiz.asksName = false
        quiz.asksCapital = false
        quiz.asksLanguage = true
        quiz.languagePoints = 100
        try family.context.save()
        return quiz
    }

    private func sitting(_ quiz: QuizSet) throws -> QuizAttempt {
        try XCTUnwrap(QuizPlay.begin(quiz, targets: QuizTarget.all(for: quiz, in: atlas), for: family.kid,
                                     in: family.context, now: TestSupport.morning))
    }

    private func record(_ choice: String, right: Set<String>, correct: String, quiz: QuizSet,
                        attempt: QuizAttempt) -> QuizAnswer? {
        QuizPlay.record(choice, correctAnswer: correct, kind: .language, country: chad, chosenCountry: nil,
                        choices: [], right: right, quiz: quiz, attempt: attempt,
                        askedAt: nil, in: family.context, now: TestSupport.morning)
    }

    func testTheSwitchStartsOffAndTheDraftRoundTrips() throws {
        var draft = QuizDraft()
        XCTAssertFalse(draft.asksLanguage)
        XCTAssertEqual(draft.languagePoints, 5)
        draft.title = "Languages"
        draft.countryIDs = ["TCD"]
        draft.asksName = false
        draft.asksCapital = false
        draft.asksFlag = false
        XCTAssertFalse(draft.isValid, "asks nothing")
        draft.asksLanguage = true
        draft.languagePoints = 15
        XCTAssertTrue(draft.isValid)

        family = try Family()
        XCTAssertTrue(QuizQueue.add(draft, by: family.parent, in: family.context, now: TestSupport.morning))
        let quiz = try XCTUnwrap(QuizQueue.quizzes(in: family.context).first)
        XCTAssertEqual(QuizDraft(quiz), draft)
        XCTAssertEqual(quiz.questionSummary, "Language")
        XCTAssertEqual(quiz.perfectPoints(in: atlas), 15)

        draft.asksName = true
        draft.asksCapital = true
        draft.asksFlag = true
        draft.languagePoints = 20
        XCTAssertTrue(QuizQueue.edit(quiz, to: draft, in: family.context, now: TestSupport.morning))
        XCTAssertEqual(QuizDraft(quiz), draft)
        XCTAssertEqual(quiz.questionSummary, "Name · Capital · Language · Flag")
    }

    func testLanguageIsAskedAfterCapitalAndOnlyWhereThereIsOne() throws {
        let targets = QuizTarget.all(countryIDs: ["TCD", "ATA"], asks: { _ in true }, in: atlas)
        let kinds = Dictionary(uniqueKeysWithValues: targets.map { ($0.country.meta.id, $0.kinds) })
        XCTAssertEqual(kinds["TCD"], [.name, .capital, .language, .flag])
        XCTAssertFalse(try XCTUnwrap(kinds["ATA"]).contains(.language), "nobody lives in Antarctica")
    }

    /// Every card with languages, against the real data: the buttons hold the
    /// main language, at most one more right one, and nothing else spoken
    /// there.
    func testEveryCardsLanguagesMakeAFairQuestion() throws {
        for country in atlas.countries {
            guard let facts = country.facts, let main = facts.languages.first else { continue }
            let spoken = Set(facts.languages + facts.languagesHeard)
            for seed: UInt64 in 0..<5 {
                let made = atlas.choices(for: .language, about: country, seed: seed)
                let shown = Set(made.all)
                XCTAssertEqual(made.correct, main, country.name)
                XCTAssertTrue(shown.contains(main), country.name)
                XCTAssertEqual(made.all.count, 4, country.name)
                XCTAssertEqual(shown.count, 4, country.name)
                XCTAssertTrue(made.right.isSubset(of: shown), country.name)
                XCTAssertTrue(made.right.isSubset(of: facts.languages), country.name)
                XCTAssertLessThanOrEqual(made.right.count, 2, country.name)
                XCTAssertTrue(shown.subtracting(made.right).isDisjoint(with: spoken),
                              "\(country.name) offers a spoken language as wrong: \(made.all)")
                XCTAssertTrue(made.countries.isEmpty, "a language belongs to no one country")
            }
        }
    }

    func testASecondRightButtonIsRightAndEarnsThePointsOnEverySitting() throws {
        for (number, points) in [(1, 100), (2, 75), (3, 50), (4, 0)] {
            let quiz = try freshQuiz()
            var attempt = try sitting(quiz)
            // The second one is only sometimes among the four: find a draw with it.
            let made = try XCTUnwrap((0..<100).lazy
                .map { self.atlas.choices(for: .language, about: self.chad, seed: $0) }
                .first { $0.right.count == 2 }, "Chad's card has two languages")
            let second = try XCTUnwrap(made.right.subtracting([made.correct]).first)
            for _ in 1..<number {
                XCTAssertNotNil(record(made.correct, right: made.right, correct: made.correct,
                                       quiz: quiz, attempt: attempt))
                QuizPlay.finish(attempt, in: family.context)
                attempt = try sitting(quiz)
            }
            let answer = try XCTUnwrap(record(second, right: made.right, correct: made.correct,
                                              quiz: quiz, attempt: attempt))
            XCTAssertEqual(answer.attemptNumber, number)
            XCTAssertTrue(answer.correct, "sitting \(number)")
            XCTAssertEqual(answer.pointsAwarded, points, "sitting \(number)")
            XCTAssertEqual(answer.chosen, second)
            XCTAssertEqual(answer.correctAnswer, made.correct, "the main language")
            XCTAssertNil(answer.chosenCountryID)
        }
    }

    func testAWrongLanguageEarnsNothingAndPicksNoCountry() throws {
        let quiz = try freshQuiz()
        let made = atlas.choices(for: .language, about: chad, seed: 5)
        let wrong = try XCTUnwrap(made.all.first { !made.right.contains($0) })
        let answer = try XCTUnwrap(record(wrong, right: made.right, correct: made.correct,
                                          quiz: quiz, attempt: try sitting(quiz)))
        XCTAssertFalse(answer.correct)
        XCTAssertEqual(answer.pointsAwarded, 0)
        XCTAssertNil(answer.chosenCountryID)
    }

    func testEweIsNotReadAsTheSheep() {
        XCTAssertEqual(CardSpeaker.pronounceable("People speak French and Ewe."), "People speak French and Eh-weh.")
        XCTAssertEqual(CardSpeaker.pronounceable("Ewert"), "Ewert")
    }

    func testCountryNamesReadWellInASentence() throws {
        let named = Dictionary(atlas.countries.map { ($0.meta.id, $0.nameInSentence) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(named["TCD"], "Chad")
        XCTAssertEqual(named["NLD"], "the Netherlands")
        XCTAssertEqual(named["COD"], "the Democratic Republic of the Congo")
        XCTAssertEqual(named["BHS"], "the Bahamas")
        XCTAssertEqual(named["ISL"], "Iceland")
    }

    func testVerdictsSayTheNetherlands() throws {
        let netherlands = try XCTUnwrap(atlas.countries.first { $0.meta.id == "NLD" })
        func verdict(_ kind: QuestionKind, picked: String) -> String {
            var asked = QuizPlayView.ActiveQuestion(
                target: netherlands.id, kind: kind, correct: "right", right: ["right"],
                choices: ["right", "PHL"], countryIDs: [:], names: ["PHL": "Philippines"],
                namesInSentence: ["PHL": "the Philippines"], flags: [:], askedAt: .now, leading: false)
            asked.picked = picked
            return QuestionCard.missed(asked, country: netherlands)
        }
        XCTAssertEqual(verdict(.name, picked: "PHL"), "Good try! It's the Netherlands.")
        XCTAssertEqual(verdict(.flag, picked: "PHL"), "Good try! That's the flag of the Philippines.")
    }

    /// Washington, D.C. ends in a full stop of its own: one is enough, on
    /// screen and read aloud.
    func testWashingtonDCDoesNotEndInTwoFullStops() throws {
        let usa = try XCTUnwrap(atlas.countries.first { $0.meta.id == "USA" })
        let capital = try XCTUnwrap(usa.facts?.capitals.first)
        XCTAssertEqual(capital, "Washington, D.C.")
        func verdict(_ correct: String) -> String {
            var asked = QuizPlayView.ActiveQuestion(
                target: usa.id, kind: .capital, correct: correct, right: [correct],
                choices: [correct, "Ottawa"], countryIDs: [:], names: [:], namesInSentence: [:], flags: [:],
                askedAt: TestSupport.morning, leading: false)
            asked.picked = "Ottawa"
            return QuestionCard.verdictText(asked, country: usa)
        }
        XCTAssertEqual(verdict(capital), "Good try! It's Washington, D.C.")
        XCTAssertEqual(verdict("Paris"), "Good try! It's Paris.")
        XCTAssertEqual([capital, "Ottawa"].map(\.endingInFullStop), ["Washington, D.C.", "Ottawa."])
        XCTAssertTrue(CountryCard.spokenSentences(for: usa).contains("The capital is Washington, D.C."))
    }

    func testEitherRightButtonCountsOnTheQuestionCard() {
        var asked = QuizPlayView.ActiveQuestion(
            target: chad.id, kind: .language, correct: "Arabic", right: ["Arabic", "French"],
            choices: ["Arabic", "French", "Hausa", "Greek"], countryIDs: [:], names: [:], namesInSentence: [:], flags: [:],
            askedAt: TestSupport.morning, leading: false)
        XCTAssertFalse(asked.isRight, "nothing picked yet")
        for (choice, right) in [("Arabic", true), ("French", true), ("Greek", false)] {
            asked.picked = choice
            XCTAssertEqual(asked.isRight, right, choice)
            XCTAssertEqual(asked.creditPercent, right ? 100 : 0, choice)
        }
    }
}
