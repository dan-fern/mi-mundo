import Foundation
import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// "Try the missed ones" (requirements §3.2) and the flag help a sitting
/// remembers (§3.3), through QuizPlay with the real atlas. The quiz is about
/// France: name (100 points), capital (50) and flag (100), so a first try
/// earns full points and a second three quarters. The rules for what stands
/// are tested in core/src/standing.rs.
@MainActor
final class MissedOnesTests: XCTestCase {
    private var family: Family!
    private var atlas: Atlas!
    private var france: AtlasCountry!
    private var quiz: QuizSet!
    private var directory: URL!
    private var context: ModelContext { family.context }
    private let now = TestSupport.morning

    override func setUp() async throws {
        family = try Family()
        // Joined before the first sitting, for kid vs. grown-ups.
        family.parent.createdAt = TestSupport.morning.addingTimeInterval(-86_400)
        atlas = try await TestSupport.atlas()
        france = try XCTUnwrap(atlas.countries.first { $0.meta.id == "FRA" })
        quiz = family.addQuiz("France", flag: true)
        quiz.namePoints = 100
        quiz.capitalPoints = 50
        quiz.flagPoints = 100
        try context.save()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("missed-ones-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Helpers

    private var targets: [QuizTarget] { QuizTarget.all(for: quiz, in: atlas) }

    private func begin(_ profile: Profile? = nil, missedOnes: Bool = false,
                       after seconds: TimeInterval = 0) -> QuizAttempt? {
        QuizPlay.begin(quiz, targets: targets, for: profile ?? family.kid, missedOnes: missedOnes,
                       in: context, now: now.addingTimeInterval(seconds))
    }

    /// Answers one question about France; `credit` 100 is right, 0 wrong,
    /// and in between a "so close" drawn flag.
    @discardableResult
    private func record(_ kind: QuestionKind, _ credit: Int, in attempt: QuizAttempt,
                        quiz: QuizSet, context: ModelContext, colourHint: Bool = false,
                        after seconds: TimeInterval = 0) throws -> QuizAnswer {
        let right: String = kind == .capital ? "Paris" : "France"
        let chosen: String = credit == 100 ? right : "Spain"
        let isFlag = kind == .flag
        var drawing: (content: FlagDrawingContent, scorePercent: Int)?
        if isFlag { drawing = (FlagDrawingContent.freehand(FlagSketch()), credit) }
        let isCorrect: Bool? = isFlag ? credit == 100 : nil
        let creditPercent: Int? = isFlag ? credit : nil
        return try XCTUnwrap(QuizPlay.record(
            isFlag ? "drawn" : chosen, correctAnswer: right, kind: kind, country: france,
            chosenCountry: nil, choices: [], isCorrect: isCorrect, creditPercent: creditPercent,
            colourHint: colourHint, drawing: drawing, quiz: quiz, attempt: attempt, askedAt: nil,
            in: context, now: now.addingTimeInterval(seconds)))
    }

    @discardableResult
    private func answer(_ attempt: QuizAttempt, _ kind: QuestionKind, _ credit: Int,
                        colourHint: Bool = false, after seconds: TimeInterval = 0) throws -> QuizAnswer {
        try record(kind, credit, in: attempt, quiz: quiz, context: context, colourHint: colourHint,
                   after: seconds)
    }

    /// A finished sitting answering these, in order.
    @discardableResult
    private func play(_ credits: [(QuestionKind, Int)], by profile: Profile? = nil,
                      missedOnes: Bool = false, after seconds: TimeInterval = 0) throws -> QuizAttempt {
        let attempt = try XCTUnwrap(begin(profile, missedOnes: missedOnes, after: seconds))
        for (kind, credit) in credits {
            try answer(attempt, kind, credit, after: seconds)
        }
        QuizPlay.finish(attempt, in: context, now: now.addingTimeInterval(seconds))
        return attempt
    }

    private func asked(_ attempt: QuizAttempt) -> [[QuestionKind]] {
        attempt.asked(of: targets).map(\.kinds)
    }

    private func standing(after sittings: [QuizAttempt]) -> [String: Int] {
        let standing = QuizPlay.standing(of: targets, after: sittings, in: context)
        return standing.reduce(into: [:]) { $0[$1.key.name] = $1.value }
    }

    private func missed(after sittings: [QuizAttempt]) -> [String] {
        let standing = QuizPlay.standing(of: targets, after: sittings, in: context)
        return QuizPlay.missed(in: standing, of: targets)
    }

    private var sittingCount: Int { family.fetchAll(QuizAttempt.self).count }

    // MARK: - What it asks

    func testAMissedOnesSittingAsksOnlyWhatIsNotFullyRightAndEarnsTheSecondTrysPoints() throws {
        let first = try play([(.name, 0), (.capital, 100), (.flag, 75)])
        XCTAssertEqual(missed(after: [first]), ["FRA|name", "FRA|flag"])

        let second = try XCTUnwrap(begin(missedOnes: true))

        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(second.number, 2)
        XCTAssertTrue(second.isMissedOnes)
        XCTAssertEqual(second.askedQuestions, ["FRA|name", "FRA|flag"])
        XCTAssertEqual(asked(second), [[.name, .flag]])
        XCTAssertEqual(second.questionCount, 2)
        XCTAssertEqual(second.perfectPoints, 200)
        XCTAssertEqual(try answer(second, .name, 100).pointsAwarded, 75)
        XCTAssertEqual(try answer(second, .flag, 100).pointsAwarded, 75)
    }

    func testWithNothingMissedThereIsNoMissedOnesSitting() throws {
        try play([(.name, 100), (.capital, 100), (.flag, 100)])

        XCTAssertNil(begin(missedOnes: true))

        XCTAssertEqual(sittingCount, 1)
        XCTAssertFalse(context.hasChanges)
    }

    // MARK: - How the quiz stands

    func testSoCloseThenWorseKeepsTheBetterAndAWholeTryStartsAfresh() throws {
        let first = try play([(.name, 0), (.capital, 100), (.flag, 75)])
        let second = try play([(.name, 100), (.flag, 50)], missedOnes: true)
        XCTAssertEqual(standing(after: [first, second]),
                       ["FRA|name": 100, "FRA|capital": 100, "FRA|flag": 75])

        let third = try XCTUnwrap(begin(missedOnes: true))
        XCTAssertEqual(third.number, 3)
        XCTAssertEqual(third.askedQuestions, ["FRA|flag"])
        XCTAssertEqual(third.questionCount, 1)
        try answer(third, .flag, 0)
        QuizPlay.finish(third, in: context, now: now)
        XCTAssertEqual(standing(after: [first, second, third])["FRA|flag"], 75)

        let whole = try XCTUnwrap(begin())
        XCTAssertEqual(whole.number, 4)
        XCTAssertFalse(whole.isMissedOnes)
        XCTAssertEqual(whole.questionCount, 3)
        XCTAssertEqual(standing(after: [first, second, third, whole]), [:], "nothing answered since")
        try answer(whole, .name, 0)
        XCTAssertEqual(standing(after: [first, second, third, whole]), ["FRA|name": 0])
        XCTAssertEqual(missed(after: [first, second, third, whole]),
                       ["FRA|name", "FRA|capital", "FRA|flag"])
    }

    func testAParentsVerdictBetweenTriesChangesWhatCountsAsMissed() throws {
        let first = try play([(.name, 100), (.capital, 100), (.flag, 75)])
        let drawing = try XCTUnwrap(family.fetchAll(FlagDrawing.self).first)

        XCTAssertTrue(DrawingReview.setVerdict(true, on: drawing, in: context))
        XCTAssertEqual(missed(after: [first]), [])
        XCTAssertNil(begin(missedOnes: true))

        XCTAssertTrue(DrawingReview.setVerdict(false, on: drawing, in: context))
        XCTAssertEqual(missed(after: [first]), ["FRA|flag"])
        XCTAssertEqual(begin(missedOnes: true)?.askedQuestions, ["FRA|flag"])
    }

    func testAParentsSittingWhoseQuestionsWereAllEditedOutBecomesTheWholeQuiz() throws {
        try play([(.name, 0), (.capital, 100), (.flag, 100)], by: family.parent)
        let unfinished = try XCTUnwrap(begin(family.parent, missedOnes: true))
        XCTAssertEqual(unfinished.askedQuestions, ["FRA|name"])

        // A parent's sittings don't lock the quiz.
        quiz.asksName = false
        try context.save()
        let resumed = try XCTUnwrap(begin(family.parent))

        XCTAssertEqual(resumed.id, unfinished.id)
        XCTAssertFalse(resumed.isMissedOnes)
        XCTAssertEqual(asked(resumed), [[.capital, .flag]])
        XCTAssertEqual(resumed.questionCount, 2)
        XCTAssertEqual(resumed.perfectPoints, 150)
    }

    func testAQuestionAddedMeanwhileIsAskedInAParentsUnfinishedSitting() throws {
        quiz.asksCapital = false
        try play([(.name, 0), (.flag, 100)], by: family.parent)
        let unfinished = try XCTUnwrap(begin(family.parent, missedOnes: true))
        XCTAssertEqual(unfinished.askedQuestions, ["FRA|name"])

        quiz.asksCapital = true
        try context.save()
        let resumed = try XCTUnwrap(begin(family.parent))

        XCTAssertEqual(resumed.id, unfinished.id)
        XCTAssertEqual(asked(resumed), [[.name, .capital]], "Never asked isn't the same as wrong")
        XCTAssertEqual(resumed.questionCount, 2)
    }

    func testTooLateToTryTheMissedOnesOnceTheQuizHasComeRoundAgain() throws {
        let finished = try play([(.name, 0), (.capital, 100), (.flag, 100)])
        // The only quiz, so it's today's again the next game day: a new run.
        let tomorrow = now.addingTimeInterval(86_400)
        XCTAssertNil(QuizPlay.begin(quiz, targets: targets, for: family.kid, missedOnes: true,
                                    ofRun: finished.run, in: context, now: tomorrow))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<QuizAttempt>()), 1, "Nothing is started")

        let next = try XCTUnwrap(begin(after: 86_400))
        XCTAssertEqual(next.run, finished.run + 1)
        XCTAssertFalse(next.isMissedOnes)
    }

    // MARK: - Stopping and coming back

    /// A store on disk, so that closing it loses whatever wasn't saved.
    @MainActor
    private struct Stored {
        /// Kept: a context traps once its container is freed.
        let container: ModelContainer
        let kid: Profile
        let quiz: QuizSet
        var context: ModelContext { container.mainContext }
    }

    private func openStore() throws -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let url = directory.appendingPathComponent("family.store")
        return try Persistence.open(schema, ModelConfiguration(schema: schema, url: url))
    }

    /// The same family and France quiz as `setUp`'s, on disk.
    private func makeStore() throws -> Stored {
        let container = try openStore()
        let context = container.mainContext
        let parent = Profile(name: "Pat", emoji: "🦉", role: .parent)
        let kid = Profile(name: "Kit", emoji: "🦊", role: .child)
        context.insert(parent)
        context.insert(kid)
        var draft = QuizDraft()
        draft.title = "France"
        draft.countryIDs = ["FRA"]
        draft.asksFlag = true
        XCTAssertTrue(QuizQueue.add(draft, by: parent, in: context, now: now))
        let quiz = try XCTUnwrap(QuizQueue.quizzes(in: context).first)
        quiz.namePoints = 100
        quiz.capitalPoints = 50
        quiz.flagPoints = 100
        try context.save()
        return Stored(container: container, kid: kid, quiz: quiz)
    }

    private func reopenStore() throws -> Stored {
        let container = try openStore()
        let context = container.mainContext
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        let kid = try XCTUnwrap(profiles.first { $0.role == .child })
        let quiz = try XCTUnwrap(QuizQueue.quizzes(in: context).first)
        return Stored(container: container, kid: kid, quiz: quiz)
    }

    private func begin(_ stored: Stored, missedOnes: Bool = false) throws -> QuizAttempt {
        let targets = QuizTarget.all(for: stored.quiz, in: atlas)
        return try XCTUnwrap(QuizPlay.begin(stored.quiz, targets: targets, for: stored.kid,
                                            missedOnes: missedOnes, in: stored.context, now: now))
    }

    @discardableResult
    private func answer(_ stored: Stored, _ attempt: QuizAttempt, _ kind: QuestionKind, _ credit: Int,
                        colourHint: Bool = false) throws -> QuizAnswer {
        try record(kind, credit, in: attempt, quiz: stored.quiz, context: stored.context,
                   colourHint: colourHint)
    }

    func testAnUnfinishedMissedOnesSittingCarriesOnAfterTheStoreIsReopened() throws {
        var secondID = UUID()
        do {
            let stored = try makeStore()
            let first = try begin(stored)
            try answer(stored, first, .name, 0)
            try answer(stored, first, .capital, 100)
            try answer(stored, first, .flag, 75)
            QuizPlay.finish(first, in: stored.context, now: now)
            let second = try begin(stored, missedOnes: true)
            try answer(stored, second, .name, 100)
            secondID = second.id
        }

        let stored = try reopenStore()
        // Not asking for the missed ones: it still carries on as it was.
        let resumed = try begin(stored)

        XCTAssertEqual(resumed.id, secondID)
        XCTAssertEqual(resumed.number, 2)
        XCTAssertNil(resumed.finishedAt)
        XCTAssertEqual(resumed.askedQuestions, ["FRA|name", "FRA|flag"])
        XCTAssertEqual(resumed.questionCount, 2)
        XCTAssertEqual(resumed.perfectPoints, 200)
        let all = try stored.context.fetch(FetchDescriptor<QuizAnswer>())
        let answers = all.filter { $0.attemptID == secondID }
        XCTAssertEqual(answers.map(\.kindRaw), ["name"])
        XCTAssertEqual(answers.map(\.correct), [true])
        XCTAssertEqual(answers.map(\.pointsAwarded), [75])
        XCTAssertEqual(all.count, 4)
    }

    func testColoursShownStayShownForTheRestOfTheSittingAcrossStopsAndReopening() throws {
        var firstID = UUID()
        do {
            let stored = try makeStore()
            let first = try begin(stored)
            firstID = first.id
            XCTAssertEqual(first.coloursShownFor, [])
            QuizPlay.helpShown(\.coloursShownFor, for: "FRA", attempt: first, in: stored.context)
            XCTAssertFalse(stored.context.hasChanges, "saved as they're shown")
            QuizPlay.helpShown(\.coloursShownFor, for: "FRA", attempt: first, in: stored.context)
            XCTAssertEqual(first.coloursShownFor, ["FRA"], "noted once")
            // The app closes here: nothing else saves.
        }

        let stored = try reopenStore()
        let resumed = try begin(stored)
        XCTAssertEqual(resumed.id, firstID)
        XCTAssertEqual(resumed.coloursShownFor, ["FRA"])
        XCTAssertEqual(resumed.outlineShownFor, [])
        // Stopped and started again, the app still open.
        XCTAssertEqual(try begin(stored).coloursShownFor, ["FRA"])
        // As the quiz screen does: the sitting says whether they were shown.
        let hint = resumed.coloursShownFor.contains("FRA")
        let drawn = try answer(stored, resumed, .flag, 100, colourHint: hint)
        XCTAssertEqual(drawn.pointsAwarded, 75, "a quarter off a first try's 100")
        XCTAssertEqual(drawn.colourHintShown, true)
        try answer(stored, resumed, .name, 100)
        try answer(stored, resumed, .capital, 100)
        QuizPlay.finish(resumed, in: stored.context, now: now)

        let next = try begin(stored)
        XCTAssertEqual(next.number, 2)
        XCTAssertEqual(next.coloursShownFor, [])
        let nextHint = next.coloursShownFor.contains("FRA")
        let unhelped = try answer(stored, next, .flag, 100, colourHint: nextHint)
        XCTAssertEqual(unhelped.pointsAwarded, 75, "a second try's full value, not 56")
        XCTAssertEqual(unhelped.colourHintShown, false)
    }

    func testAnOutlineShownIsRememberedForTheSittingOnly() throws {
        var firstID = UUID()
        do {
            let stored = try makeStore()
            let first = try begin(stored)
            firstID = first.id
            QuizPlay.helpShown(\.outlineShownFor, for: "FRA", attempt: first, in: stored.context)
            XCTAssertFalse(stored.context.hasChanges, "saved as it's shown")
        }

        let stored = try reopenStore()
        let resumed = try begin(stored)
        XCTAssertEqual(resumed.id, firstID)
        XCTAssertEqual(resumed.outlineShownFor, ["FRA"])
        XCTAssertEqual(resumed.coloursShownFor, [])
        QuizPlay.finish(resumed, in: stored.context, now: now)
        XCTAssertEqual(try begin(stored).outlineShownFor, [])
    }

    // MARK: - What else reads it

    func testTheBalanceAndStatsCountItAndKidVsGrownUpsDoesNot() throws {
        try play([(.name, 100), (.capital, 0), (.flag, 100)], by: family.parent)
        let first = try play([(.name, 0), (.capital, 100), (.flag, 75)], after: 60)
        XCTAssertEqual(try Rewards.balance(for: family.kid.id, in: context).earned, 125)
        let endScreen = try XCTUnwrap(Versus.endScreen(for: first, in: context))
        let tile = try XCTUnwrap(Versus.boardTile(kidID: family.kid.id, in: context))

        let second = try play([(.name, 100), (.flag, 100)], missedOnes: true, after: 120)

        XCTAssertEqual(try Rewards.balance(for: family.kid.id, in: context).earned, 275)
        XCTAssertEqual(standing(after: [first, second]),
                       ["FRA|name": 100, "FRA|capital": 100, "FRA|flag": 100])
        XCTAssertNil(Versus.endScreen(for: second, in: context))
        XCTAssertEqual(Versus.endScreen(for: first, in: context), endScreen)
        XCTAssertEqual(Versus.boardTile(kidID: family.kid.id, in: context), tile)

        let data = try KidStatsData.load(kidID: family.kid.id, in: context)
        let stats = data.stats(in: .everywhere, of: StatsPlaces(atlas: atlas), window: .allTime,
                               today: Attendance.today(now: now))
        let country = try XCTUnwrap(stats.countries.first { $0.countryId == "FRA" })
        let name = try XCTUnwrap(country.kinds.first { $0.kind == .name })
        XCTAssertEqual(name.rounds.map(\.tries), [[.missed, .right]])
        XCTAssertEqual(name.rounds.map(\.label), [.pickedUp(onTry: 2)])
        let capital = try XCTUnwrap(country.kinds.first { $0.kind == .capital })
        XCTAssertEqual(capital.rounds.map(\.tries), [[.right]], "not asked again")
        XCTAssertEqual(capital.rounds.map(\.label), [.knewIt])
    }
}
