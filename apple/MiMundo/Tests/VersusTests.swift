import Foundation
import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// Kid vs. grown-ups' wiring (§3.8): which stored rows reach the Rust core
/// and what the app says. The rules themselves are tested in
/// core/src/versus.rs.
@MainActor
final class VersusTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }
    private var quiz: QuizSet!
    private var dad: Profile { family.parent }
    private var kid: Profile { family.kid }

    override func setUp() async throws {
        family = try Family()
        family.parent.name = "Dad"
        family.parent.createdAt = Date(timeIntervalSince1970: 1_000)
        try context.save()
        quiz = family.addQuiz("Europe", ["FRA", "DEU"])
    }

    @discardableResult
    private func profile(_ name: String, _ role: Role, joined: TimeInterval = 2_000) throws -> Profile {
        let profile = Profile(name: name, emoji: "🐸", role: role,
                              createdAt: Date(timeIntervalSince1970: joined))
        context.insert(profile)
        try context.save()
        return profile
    }

    /// Stores one sitting with an answer per entry of `credits` (each worth
    /// up to 10 points; 100 is right).
    @discardableResult
    private func sit(_ profile: Profile, _ credits: [Int], quiz other: QuizSet? = nil, run: Int = 1,
                     number: Int = 1, finished: Bool = true, asked: Int? = nil,
                     kinds: [QuestionKind]? = nil, at date: Date = TestSupport.morning) throws -> QuizAttempt {
        let attempt = QuizAttempt(profile: profile, quiz: other ?? quiz, run: run,
                                  day: Attendance.today(now: date), number: number,
                                  startedAt: date, targets: [])
        attempt.questionCount = asked ?? credits.count
        attempt.finishedAt = finished ? date.addingTimeInterval(60) : nil
        context.insert(attempt)
        for (index, credit) in credits.enumerated() {
            context.insert(QuizAnswer(attempt: attempt, countryID: "C\(index)", kind: kinds?[index] ?? .flag,
                                      chosen: "x", chosenCountryID: nil, correctAnswer: "y",
                                      choices: [], basePoints: 10, multipleChoice: false,
                                      creditPercent: credit, askedAt: nil, answeredAt: date))
        }
        try context.save()
        return attempt
    }

    private func tile() -> Versus.BoardTile? { Versus.boardTile(kidID: kid.id, in: context) }
    private func endScreen(_ attempt: QuizAttempt) -> VersusQuiz? { Versus.endScreen(for: attempt, in: context) }

    // MARK: - Hidden unless a grown-up played

    func testNothingShowsWhenNoGrownUpHasPlayed() throws {
        let mine = try sit(kid, [100, 100])
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
    }

    func testNothingShowsWithNoGrownUpProfile() throws {
        let mine = try sit(kid, [100, 100])
        context.delete(dad)
        try context.save()
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
    }

    func testAnUnfinishedGrownUpTryIsLeftOut() throws {
        // Left part-way: one of two questions answered.
        try sit(dad, [100], finished: false, asked: 2)
        let mine = try sit(kid, [100, 100])
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
    }

    func testAnUnfinishedKidTryShowsNothing() throws {
        try sit(dad, [100, 100])
        let mine = try sit(kid, [100], finished: false, asked: 2)
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
    }

    /// Closed after the last answer but before "Next": not marked finished,
    /// but every question was answered, so it counts.
    func testEveryQuestionAnsweredCountsAsFinished() throws {
        try sit(dad, [0, 0], finished: false)
        try sit(kid, [100, 100], finished: false)
        XCTAssertEqual(tile()?.latest.mood, .beatAGrownUp)
    }

    /// A grown-up who played before Language was turned on was asked other
    /// questions, so the scores don't compare.
    func testATryThatAskedOtherKindsIsLeftOut() throws {
        try sit(dad, [100, 100], kinds: [.capital, .capital])
        let mine = try sit(kid, [100, 100], kinds: [.capital, .language])
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
        let mum = try profile("Mum", .parent)
        try sit(mum, [0, 0], kinds: [.capital, .language])
        XCTAssertEqual(endScreen(mine)?.grownUps.map(\.name), ["Mum"])
    }

    func testAGrownUpOnAnotherRunOfTheQuizIsLeftOut() throws {
        try sit(dad, [100, 100], run: 1)
        let mine = try sit(kid, [100, 100], run: 2)
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
    }

    func testNoEndScreenForARetakeOrAGrownUpsOwnSitting() throws {
        let theirs = try sit(dad, [100, 0])
        try sit(kid, [0, 0])
        let retake = try sit(kid, [100, 100], number: 2)
        XCTAssertNil(endScreen(retake))
        XCTAssertNil(endScreen(theirs))
    }

    // MARK: - Comparisons

    func testOneGrownUpOnTheSameRunIsComparedKidFirst() throws {
        try sit(dad, [100, 0])
        let mine = try sit(kid, [100, 100])
        let result = try XCTUnwrap(endScreen(mine))
        XCTAssertEqual(result.kid, VersusScore(points: 20, right: 2, questions: 2, percentRight: 100))
        XCTAssertEqual(result.grownUps.map(\.name), ["Dad"])
        XCTAssertEqual(result.grownUps.first?.score,
                       VersusScore(points: 10, right: 1, questions: 2, percentRight: 50))
        XCTAssertEqual(result.grownUps.first?.outcome, .kidAhead)
        XCTAssertEqual(result.grownUps.first?.gap, 10)
        XCTAssertEqual(result.mood, .beatAGrownUp)
        XCTAssertEqual(tile()?.latest, result)
        XCTAssertEqual(tile()?.board.quizzesWon, 1)
    }

    func testOnlyAGrownUpsFirstTryCounts() throws {
        try sit(dad, [100, 0])
        try sit(dad, [100, 100], number: 2)
        let mine = try sit(kid, [100, 100])
        XCTAssertEqual(endScreen(mine)?.grownUps.map(\.score.points), [10])
    }

    func testARetakeAloneIsNotAnEntry() throws {
        try sit(dad, [100, 100], number: 2)
        let mine = try sit(kid, [100, 100])
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
    }

    func testTwoGrownUpsAreListedOldestProfileFirst() throws {
        // Added after Dad, but the older profile.
        let mom = try profile("Mom", .parent, joined: 500)
        try sit(dad, [0, 0])
        try sit(mom, [100, 100])
        let mine = try sit(kid, [100, 0])
        let result = try XCTUnwrap(endScreen(mine))
        XCTAssertEqual(result.grownUps.map(\.name), ["Mom", "Dad"])
        XCTAssertEqual(result.grownUps.map(\.outcome), [.grownUpAhead, .kidAhead])
        XCTAssertEqual(result.mood, .beatAGrownUp)
        XCTAssertEqual(VersusWords.headline(result), "You beat Dad!")
    }

    func testAnArchivedGrownUpIsLeftOut() throws {
        let mom = try profile("Mom", .parent, joined: 3_000)
        try sit(dad, [0, 0])
        try sit(mom, [100, 100])
        mom.archivedAt = TestSupport.morning
        try context.save()
        let mine = try sit(kid, [100, 0])
        XCTAssertEqual(endScreen(mine)?.grownUps.map(\.name), ["Dad"])

        dad.archivedAt = TestSupport.morning
        try context.save()
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())
    }

    func testATieSaysSo() throws {
        try sit(dad, [100, 0])
        let mine = try sit(kid, [0, 100])
        let result = try XCTUnwrap(endScreen(mine))
        XCTAssertEqual(result.mood, .tied)
        XCTAssertEqual(VersusWords.headline(result), "You tied with Dad!")
        XCTAssertEqual(tile()?.board.quizzesWon, 0)
    }

    func testPartCreditEarnsPointsButIsNotRight() throws {
        try sit(dad, [0])
        let mine = try sit(kid, [75])
        let result = try XCTUnwrap(endScreen(mine))
        XCTAssertGreaterThan(result.kid.points, 0)
        XCTAssertLessThan(result.kid.points, 10)
        XCTAssertEqual(result.kid.right, 0)
        XCTAssertEqual(result.kid.percentRight, 0)
    }

    // MARK: - Siblings

    func testASiblingsSittingsNeverShowUp() throws {
        let sibling = try profile("Sib", .child)
        try sit(sibling, [100, 100])
        let mine = try sit(kid, [100, 0])
        XCTAssertNil(endScreen(mine))
        XCTAssertNil(tile())

        try sit(dad, [0, 0])
        XCTAssertEqual(endScreen(mine)?.grownUps.map(\.name), ["Dad"])
        XCTAssertEqual(tile()?.latest.grownUps.map(\.name), ["Dad"])
    }

    func testASiblingsRowsAreNotEvenFetched() throws {
        let sibling = try profile("Sib", .child)
        try sit(sibling, [100])
        let theirs = try sit(dad, [100])
        let mine = try sit(kid, [100])
        let wanted = Set([theirs.id, mine.id])

        let oneRun = try context.fetch(FetchDescriptor(
            predicate: Versus.firstSittings(kidID: kid.id, quizID: quiz.id, run: 1)))
        XCTAssertEqual(Set(oneRun.map(\.id)), wanted)
        let all = try context.fetch(FetchDescriptor(predicate: Versus.firstSittings(kidID: kid.id)))
        XCTAssertEqual(Set(all.map(\.id)), wanted)
        let grownUps = try context.fetch(FetchDescriptor(predicate: Versus.grownUps))
        XCTAssertEqual(grownUps.map(\.id), [dad.id])
        let answers = try context.fetch(FetchDescriptor(predicate: Versus.answers(in: all.map(\.id))))
        XCTAssertEqual(Set(answers.map(\.attemptID)), wanted)
    }

    // MARK: - The board

    func testTheTileShowsTheLatestComparedQuizEvenOnceRemoved() throws {
        let asia = family.addQuiz("Asia", ["JPN"])
        let africa = family.addQuiz("Africa", ["KEN"])
        try sit(dad, [0], at: TestSupport.morning)
        try sit(kid, [100], at: TestSupport.morning)
        try sit(dad, [0], quiz: asia, at: TestSupport.nextMorning)
        try sit(kid, [100], quiz: asia, at: TestSupport.nextMorning)
        // Later still, but no grown-up played it.
        try sit(kid, [100], quiz: africa, at: TestSupport.morning(plusDays: 2))

        XCTAssertEqual(tile()?.quizTitle, "Asia")
        XCTAssertEqual(tile()?.latest.quizId, asia.id.uuidString)
        XCTAssertEqual(tile()?.board.quizzesWon, 2)

        asia.removedAt = TestSupport.morning(plusDays: 3)
        try context.save()
        XCTAssertEqual(tile()?.quizTitle, "Asia")
    }

    func testEachRunCountsAsAQuizWon() throws {
        for run in 1...2 {
            try sit(dad, [0], run: run)
            try sit(kid, [100], run: run)
        }
        XCTAssertEqual(tile()?.board.quizzesWon, 2)
    }

    // MARK: - Through the real quiz flow

    /// Opened, then edited by a parent before anything was answered, then
    /// played: the sitting records the quiz that was played.
    func testReopeningAnUnansweredSittingRecordsTheEditedQuiz() async throws {
        let atlas = try await TestSupport.atlas()
        let before = try XCTUnwrap(QuizPlay.begin(quiz, targets: QuizTarget.all(for: quiz, in: atlas),
                                                  for: kid, in: context, now: TestSupport.morning))
        XCTAssertEqual(Set(before.quizCountryIDs), ["FRA", "DEU"])

        quiz.countryIDs = ["FRA", "ESP", "ITA"]
        let targets = QuizTarget.all(for: quiz, in: atlas)
        let after = try XCTUnwrap(QuizPlay.begin(quiz, targets: targets, for: kid, in: context,
                                                 now: TestSupport.morning))
        XCTAssertEqual(after.id, before.id, "Carries on the same sitting")
        XCTAssertEqual(Set(after.quizCountryIDs), ["FRA", "ESP", "ITA"])
        XCTAssertEqual(after.questionCount, targets.reduce(0) { $0 + $1.kinds.count })

        // Once something is answered, the snapshot stays as it was.
        let target = try XCTUnwrap(targets.first)
        let kind = try XCTUnwrap(target.kinds.first)
        XCTAssertNotNil(QuizPlay.record("x", correctAnswer: "y", kind: kind, country: target.country,
                                        chosenCountry: nil, choices: [], quiz: quiz, attempt: after,
                                        askedAt: nil, in: context, now: TestSupport.morning))
        quiz.countryIDs = ["FRA"] // (the editor would refuse this now; the model doesn't)
        let again = try XCTUnwrap(QuizPlay.begin(quiz, targets: QuizTarget.all(for: quiz, in: atlas),
                                                 for: kid, in: context, now: TestSupport.morning))
        XCTAssertEqual(again.id, after.id)
        XCTAssertEqual(Set(again.quizCountryIDs), ["FRA", "ESP", "ITA"])
    }

    func testSittingsMadeByPlayingAreCompared() async throws {
        let atlas = try await TestSupport.atlas()
        let targets = QuizTarget.all(for: quiz, in: atlas)
        XCTAssertEqual(targets.count, 2)

        func play(_ profile: Profile, rightAnswers: Int) throws -> QuizAttempt {
            let attempt = try XCTUnwrap(QuizPlay.begin(quiz, targets: targets, for: profile,
                                                       in: context, now: TestSupport.morning))
            var left = rightAnswers
            for target in targets {
                for kind in target.kinds {
                    let chosen = left > 0 ? "Right" : "Wrong"
                    left -= 1
                    XCTAssertNotNil(QuizPlay.record(chosen, correctAnswer: "Right", kind: kind,
                                                    country: target.country, chosenCountry: nil, choices: [],
                                                    right: kind == .language ? ["Right"] : nil,
                                                    quiz: quiz, attempt: attempt, askedAt: nil,
                                                    in: context, now: TestSupport.morning))
                }
            }
            QuizPlay.finish(attempt, in: context, now: TestSupport.morning)
            return attempt
        }

        let questions = targets.reduce(0) { $0 + $1.kinds.count }
        _ = try play(dad, rightAnswers: 1)
        let mine = try play(kid, rightAnswers: questions)

        let result = try XCTUnwrap(endScreen(mine))
        XCTAssertEqual(Int(result.kid.questions), questions)
        XCTAssertEqual(Int(result.kid.right), questions)
        XCTAssertEqual(result.grownUps.map(\.score.right), [1])
        XCTAssertEqual(result.mood, .beatAGrownUp)
        XCTAssertEqual(tile()?.quizTitle, "Europe")

        XCTAssertNil(endScreen(try play(kid, rightAnswers: questions)))
    }

    /// Swapping capitals for flags (edited before any kid answered) makes
    /// it another quiz, even with as many questions.
    func testAGrownUpWhoPlayedDifferentKindsOfQuestionIsLeftOut() async throws {
        let atlas = try await TestSupport.atlas()
        func sitting(_ profile: Profile) throws -> QuizAttempt {
            let targets = QuizTarget.all(for: quiz, in: atlas)
            let attempt = QuizAttempt(profile: profile, quiz: quiz, run: 1, day: 0, number: 1,
                                      startedAt: TestSupport.morning, targets: targets)
            attempt.finishedAt = TestSupport.morning
            context.insert(attempt)
            for target in targets {
                for kind in target.kinds {
                    context.insert(QuizAnswer(attempt: attempt, countryID: target.country.meta.id, kind: kind,
                                              chosen: "x", chosenCountryID: nil, correctAnswer: "x",
                                              choices: [], basePoints: quiz.basePoints(for: kind),
                                              multipleChoice: false, askedAt: nil,
                                              answeredAt: TestSupport.morning))
                }
            }
            try context.save()
            return attempt
        }

        // Equal points, so only the kinds of question tell them apart.
        quiz.flagPoints = quiz.capitalPoints
        let theirs = try sitting(dad)
        quiz.asksCapital = false
        quiz.asksFlag = true
        let mine = try sitting(kid)
        XCTAssertEqual(theirs.questionCount, mine.questionCount)
        XCTAssertEqual(theirs.perfectPoints, mine.perfectPoints)

        XCTAssertNil(endScreen(mine))
    }

    // MARK: - Records

    func testRecordsCarryEverythingTheRustCoreNeeds() throws {
        dad.createdAt = Date(timeIntervalSince1970: 1_000.9)
        XCTAssertEqual(Versus.players([dad]),
                       [VersusPlayer(id: dad.id.uuidString, name: "Dad", joinedAt: 1_000)])

        let attempt = try sit(dad, [100], run: 3, number: 2, finished: false)
        XCTAssertEqual(Versus.sittings([attempt]), [
            VersusSitting(id: attempt.id.uuidString, playerId: dad.id.uuidString, quizId: quiz.id.uuidString,
                          run: 3, number: 2, startedAt: Int64(TestSupport.morning.timeIntervalSince1970),
                          finished: false, questionCount: 1, countryIds: ["FRA", "DEU"],
                          perfectPoints: Int64(attempt.perfectPoints)),
        ])
        let stored = family.fetchAll(QuizAnswer.self)
        // A second try's answer is worth less than 10: the stored points are sent.
        XCTAssertEqual(Versus.answers(stored),
                       [VersusAnswer(sittingId: attempt.id.uuidString, kind: "flag", right: true,
                                     points: Int64(stored.first?.pointsAwarded ?? -1))])
    }

    // MARK: - Words

    private func score(_ points: Int64, right: UInt32 = 8, of questions: UInt32 = 10) -> VersusScore {
        VersusScore(points: points, right: right, questions: questions, percentRight: right * 100 / questions)
    }

    private func grownUp(_ name: String, _ outcome: VersusOutcome, points: Int64 = 38,
                         gap: Int64 = 4) -> VersusGrownUp {
        VersusGrownUp(id: name, name: name, score: score(points), outcome: outcome, gap: gap)
    }

    private func compared(_ grownUps: [VersusGrownUp], _ mood: VersusMood) -> VersusQuiz {
        VersusQuiz(quizId: "q", run: 1, kid: score(42), grownUps: grownUps, mood: mood)
    }

    func testScoreWords() {
        let result = compared([grownUp("Dad", .kidAhead)], .beatAGrownUp)
        XCTAssertEqual(VersusWords.right(result.kid), "8 of 10 right")
        XCTAssertEqual(VersusWords.spoken(name: "You", result.kid), "You: 42 points, 8 of 10 right, 80 percent.")
        XCTAssertEqual(VersusWords.spoken(name: "Dad", score(1, right: 1)),
                       "Dad: 1 point, 1 of 10 right, 10 percent.")
        XCTAssertEqual(VersusWords.spoken(result), [
            "You beat Dad!",
            "You: 42 points, 8 of 10 right, 80 percent.",
            "Dad: 38 points, 8 of 10 right, 80 percent.",
        ])
        // The read-aloud button leaves the percentages out.
        XCTAssertEqual(VersusWords.spoken(result, percent: false), [
            "You beat Dad!",
            "You: 42 points, 8 of 10 right.",
            "Dad: 38 points, 8 of 10 right.",
        ])
    }

    func testHeadlines() {
        let dadBeaten = grownUp("Dad", .kidAhead)
        let momBeaten = grownUp("Mom", .kidAhead)
        XCTAssertEqual(VersusWords.headline(compared([dadBeaten], .beatAGrownUp)), "You beat Dad!")
        XCTAssertEqual(VersusWords.headline(compared([momBeaten, dadBeaten], .beatAGrownUp)),
                       "You beat Mom and Dad!")
        XCTAssertEqual(VersusWords.headline(compared([dadBeaten, grownUp("Mom", .tied)], .beatAGrownUp)),
                       "You beat Dad! You tied with Mom!")
        XCTAssertEqual(VersusWords.headline(compared([grownUp("Dad", .tied)], .tied)), "You tied with Dad!")

        let ahead = [grownUp("Dad", .grownUpAhead, gap: 9), grownUp("Mom", .grownUpAhead, gap: 3)]
        XCTAssertEqual(VersusWords.headline(compared(ahead, .behind(nearestAhead: "Mom"))),
                       "Mom is 3 points ahead. Try to beat them next quiz!")
        let close = [grownUp("Mom", .grownUpAhead, gap: 1)]
        XCTAssertEqual(VersusWords.headline(compared(close, .behind(nearestAhead: "Mom"))),
                       "Mom is 1 point ahead. Try to beat them next quiz!")
    }

    func testQuizzesWonWords() {
        XCTAssertNil(VersusWords.quizzesWon(0))
        XCTAssertEqual(VersusWords.quizzesWon(1), "You've beaten a grown-up on 1 quiz!")
        XCTAssertEqual(VersusWords.quizzesWon(3), "You've beaten a grown-up on 3 quizzes!")
    }

    func testTheTileReadsTheQuizTheScoresAndTheWins() throws {
        try sit(dad, [0])
        try sit(kid, [100])
        let spoken = VersusWords.boardSpoken(try XCTUnwrap(tile()))
        XCTAssertEqual(spoken, "Me vs. grown-ups. Europe. You beat Dad! "
                       + "You: 10 points, 1 of 1 right, 100 percent. "
                       + "Dad: 0 points, 0 of 1 right, 0 percent. "
                       + "You've beaten a grown-up on 1 quiz!")
        XCTAssertEqual(VersusWords.boardSpoken(try XCTUnwrap(tile()), percent: false),
                       "Me vs. grown-ups. Europe. You beat Dad! You: 10 points, 1 of 1 right. "
                       + "Dad: 0 points, 0 of 1 right. You've beaten a grown-up on 1 quiz!")
    }

    func testAGrownUpsEndScreenSaysTheirPointsAreForComparing() {
        XCTAssertTrue(VersusWords.grownUpNote(forAttempt: 1).hasPrefix("Your first try is the score"))
        XCTAssertTrue(VersusWords.grownUpNote(forAttempt: 2).hasPrefix("Only your first try counts"))
        XCTAssertFalse(VersusWords.grownUpNote(forAttempt: 1).contains("earned"))
    }
}
