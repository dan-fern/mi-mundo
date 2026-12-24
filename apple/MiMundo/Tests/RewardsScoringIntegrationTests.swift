import Foundation
import SwiftData
import XCTest
@testable import MiMundo

/// How real quiz play (QuizPlay) and a parent's drawing review
/// (DrawingReview) feed a kid's rewards balance. Answers are recorded
/// through the app's own functions; expected points come from the quiz's
/// base points (name 100, capital 50, flag 100) and the scoring rules: a
/// first sitting earns full points, the second three quarters, a mirror
/// image three quarters of the sitting's points.
@MainActor
final class RewardsScoringIntegrationTests: XCTestCase {
    private var family: Family!
    private var atlas: Atlas!
    private var france: AtlasCountry!
    private var quiz: QuizSet!
    private var context: ModelContext { family.context }

    override func setUp() async throws {
        family = try Family()
        atlas = try await TestSupport.atlas()
        france = try XCTUnwrap(atlas.countries.first { $0.meta.id == "FRA" })
        quiz = family.addQuiz("France", flag: true)
        quiz.namePoints = 100
        quiz.capitalPoints = 50
        quiz.flagPoints = 100
    }

    // MARK: - Helpers

    private var targets: [QuizTarget] { QuizTarget.all(for: quiz, in: atlas) }

    private func sitting(_ profile: Profile? = nil) throws -> QuizAttempt {
        try XCTUnwrap(QuizPlay.begin(quiz, targets: targets, for: profile ?? family.kid,
                                     in: context, now: TestSupport.morning))
    }

    @discardableResult
    private func answer(_ attempt: QuizAttempt, kind: QuestionKind, chosen: String? = nil,
                        isCorrect: Bool? = nil, creditPercent: Int? = nil,
                        drawing: (content: FlagDrawingContent, scorePercent: Int)? = nil) throws -> QuizAnswer {
        let capital = france.facts?.capitals.first ?? "Paris"
        let correctAnswer = kind == .capital ? capital : "France"
        return try XCTUnwrap(QuizPlay.record(
            chosen ?? correctAnswer, correctAnswer: correctAnswer, kind: kind, country: france,
            chosenCountry: nil, choices: [correctAnswer, "Spain"], right: kind == .language ? [correctAnswer] : nil, isCorrect: isCorrect,
            creditPercent: creditPercent, drawing: drawing, quiz: quiz, attempt: attempt,
            askedAt: nil, in: context, now: TestSupport.morning))
    }

    /// A drawn flag the app only gave part credit to.
    @discardableResult
    private func partlyRightDrawing(_ attempt: QuizAttempt, creditPercent: Int = 75) throws -> QuizAnswer {
        try answer(attempt, kind: .flag, chosen: "drawn", isCorrect: false, creditPercent: creditPercent,
                   drawing: (FlagDrawingContent.freehand(FlagSketch()), 40))
    }

    private func drawing() throws -> FlagDrawing {
        try XCTUnwrap(family.fetchAll(FlagDrawing.self).first)
    }

    private func reward(_ name: String = "Ice cream", cost: Int) throws -> Reward {
        let reward = Reward(name: name, emoji: "🍦", cost: cost)
        context.insert(reward)
        try context.save()
        return reward
    }

    private func refusal(_ result: Result<Redemption, Rewards.RedeemError>) -> Rewards.RedeemError? {
        if case .failure(let error) = result { error } else { nil }
    }

    private var balance: PointsBalance { try! Rewards.balance(for: family.kid.id, in: context) }

    private struct QueueSnapshot: Equatable {
        var current: UUID?
        var position: Int
        var run: Int
        var day: Int32
        var attemptedByKid: Bool
        var started: Bool
    }

    private func queueSnapshot() throws -> QueueSnapshot {
        let record = try XCTUnwrap(family.record)
        return QueueSnapshot(current: record.currentQuizID, position: record.position, run: record.run,
                             day: record.day, attemptedByKid: record.attemptedByKid, started: record.started)
    }

    // MARK: - Tests

    func testAKidsBalanceIsWhatTheirPlayedSittingAwarded() throws {
        let attempt = try sitting()
        XCTAssertEqual(attempt.perfectPoints, 250)
        var awarded: [QuizAnswer] = []
        for target in targets {
            for kind in target.kinds {
                switch kind {
                case .name, .capital, .language:
                    awarded.append(try answer(attempt, kind: kind))
                case .flag:
                    awarded.append(try answer(attempt, kind: .flag, chosen: "drawn", isCorrect: true,
                                              drawing: (FlagDrawingContent.freehand(FlagSketch()), 95)))
                }
            }
        }
        QuizPlay.finish(attempt, in: context, now: TestSupport.morning)
        XCTAssertEqual(awarded.map(\.pointsAwarded).sorted(), [50, 100, 100], "name, capital and flag: first try")
        XCTAssertEqual(balance, PointsBalance(earned: awarded.reduce(0) { $0 + $1.pointsAwarded }, spent: 0))
        XCTAssertEqual(balance.available, 250, "a perfect first sitting earns the quiz's perfect points")
    }

    func testAParentPlayingTheSameQuizAddsNothingToTheKidsBalance() throws {
        let parentSitting = try sitting(family.parent)
        let parentAnswer = try answer(parentSitting, kind: .name)
        QuizPlay.finish(parentSitting, in: context, now: TestSupport.morning)
        XCTAssertEqual(parentAnswer.pointsAwarded, 100, "the parent's points are only for comparing")
        XCTAssertEqual(balance, PointsBalance(earned: 0, spent: 0))

        let kidAnswer = try answer(try sitting(), kind: .name)
        XCTAssertEqual(kidAnswer.pointsAwarded, 100, "the kid's own sitting is not a retake of the parent's")
        XCTAssertEqual(balance, PointsBalance(earned: 100, spent: 0))
    }

    func testARetakeAddsTheRetakesLowerPoints() throws {
        let first = try sitting()
        let firstAnswer = try answer(first, kind: .name)
        QuizPlay.finish(first, in: context, now: TestSupport.morning)
        XCTAssertEqual(balance.earned, 100)

        let second = try sitting()
        XCTAssertEqual(second.number, 2)
        let retakeAnswer = try answer(second, kind: .name)
        XCTAssertEqual(firstAnswer.pointsAwarded, 100)
        XCTAssertEqual(retakeAnswer.pointsAwarded, 75, "the second sitting earns three quarters")
        XCTAssertEqual(balance.earned, 175)
        XCTAssertEqual(balance.available, 175)
    }

    func testAParentMarkingAPartlyRightDrawingRightRaisesTheBalanceToFull() throws {
        let attempt = try sitting()
        try partlyRightDrawing(attempt, creditPercent: 75)
        XCTAssertEqual(balance.earned, 75, "the app's three quarters")

        XCTAssertTrue(DrawingReview.setVerdict(true, on: try drawing(), in: context))
        XCTAssertEqual(balance, PointsBalance(earned: 100, spent: 0))
    }

    func testPointsSpentBeforeAParentMarksTheDrawingRightStillCountAndTheRiseIsAvailable() throws {
        try partlyRightDrawing(try sitting(), creditPercent: 75)
        let ice = try reward(cost: 70)
        XCTAssertNoThrow(try Rewards.redeem(ice, by: family.kid, in: context).get())
        XCTAssertEqual(balance, PointsBalance(earned: 75, spent: 70))
        XCTAssertEqual(balance.available, 5)

        XCTAssertTrue(DrawingReview.setVerdict(true, on: try drawing(), in: context))
        XCTAssertEqual(balance, PointsBalance(earned: 100, spent: 70))
        XCTAssertEqual(balance.available, 30)
    }

    func testMarkedWrongAfterThePointsWereSpentLeavesNothingAndRefusesAPurchase() throws {
        try partlyRightDrawing(try sitting(), creditPercent: 75)
        let ice = try reward(cost: 60)
        XCTAssertNoThrow(try Rewards.redeem(ice, by: family.kid, in: context).get())

        XCTAssertTrue(DrawingReview.setVerdict(false, on: try drawing(), in: context))
        XCTAssertEqual(balance, PointsBalance(earned: 0, spent: 60))
        XCTAssertEqual(balance.available, 0, "no debt is shown")

        let cheap = try reward("Sticker", cost: 1)
        XCTAssertEqual(refusal(Rewards.redeem(cheap, by: family.kid, in: context)), .notEnoughPoints)
        XCTAssertEqual(family.fetchAll(Redemption.self).count, 1, "the refused purchase left nothing behind")
    }

    func testClearingTheVerdictRestoresTheAppsShare() throws {
        try partlyRightDrawing(try sitting(), creditPercent: 75)
        let drawing = try drawing()
        XCTAssertTrue(DrawingReview.setVerdict(false, on: drawing, in: context))
        XCTAssertEqual(balance.earned, 0)
        XCTAssertTrue(DrawingReview.setVerdict(nil, on: drawing, in: context))
        XCTAssertEqual(balance.earned, 75, "back to the app's three quarters, not full or nothing")

        XCTAssertTrue(DrawingReview.setVerdict(true, on: drawing, in: context))
        XCTAssertEqual(balance.earned, 100)
        XCTAssertTrue(DrawingReview.setVerdict(nil, on: drawing, in: context))
        XCTAssertEqual(balance.earned, 75)
    }

    func testTheBalanceAfterClearingAMarkedWrongVerdictCanBeSpentAgain() throws {
        try partlyRightDrawing(try sitting(), creditPercent: 75)
        let drawing = try drawing()
        XCTAssertTrue(DrawingReview.setVerdict(false, on: drawing, in: context))
        let ice = try reward(cost: 50)
        XCTAssertEqual(refusal(Rewards.redeem(ice, by: family.kid, in: context)), .notEnoughPoints)

        XCTAssertTrue(DrawingReview.setVerdict(nil, on: drawing, in: context))
        XCTAssertNoThrow(try Rewards.redeem(ice, by: family.kid, in: context).get())
        XCTAssertEqual(balance, PointsBalance(earned: 75, spent: 50))
    }

    func testSpendingDoesNotChangeTheQueueOrTheAttempts() throws {
        let attempt = try sitting()
        try answer(attempt, kind: .name)
        try answer(attempt, kind: .capital)
        QuizPlay.finish(attempt, in: context, now: TestSupport.morning)
        XCTAssertEqual(balance.earned, 150)

        let queueBefore = try queueSnapshot()
        let attemptsBefore = family.fetchAll(QuizAttempt.self).map { ($0.id, $0.number, $0.run, $0.finishedAt) }
        let answersBefore = family.fetchAll(QuizAnswer.self).map { ($0.id, $0.pointsAwarded, $0.attemptNumber) }
        let quizIDsBefore = QuizQueue.quizzes(in: context).map(\.id)

        let ice = try reward(cost: 40)
        let first = try Rewards.redeem(ice, by: family.kid, in: context, now: TestSupport.morning).get()
        let second = try Rewards.redeem(ice, by: family.kid, in: context, now: TestSupport.morning).get()
        XCTAssertTrue(Rewards.markGiven(first, in: context, now: TestSupport.morning))
        XCTAssertTrue(Rewards.cancel(second, in: context, now: TestSupport.morning))
        XCTAssertEqual(balance, PointsBalance(earned: 150, spent: 40))

        XCTAssertEqual(try queueSnapshot(), queueBefore)
        XCTAssertEqual(QuizQueue.quizzes(in: context).map(\.id), quizIDsBefore)
        let attemptsAfter = family.fetchAll(QuizAttempt.self).map { ($0.id, $0.number, $0.run, $0.finishedAt) }
        XCTAssertEqual(attemptsAfter.count, attemptsBefore.count)
        XCTAssertEqual(attemptsAfter.map(\.0), attemptsBefore.map(\.0))
        XCTAssertEqual(attemptsAfter.map(\.1), attemptsBefore.map(\.1))
        XCTAssertEqual(attemptsAfter.map(\.2), attemptsBefore.map(\.2))
        XCTAssertEqual(attemptsAfter.map(\.3), attemptsBefore.map(\.3))
        let answersAfter = family.fetchAll(QuizAnswer.self).map { ($0.id, $0.pointsAwarded, $0.attemptNumber) }
        XCTAssertEqual(answersAfter.count, answersBefore.count)
        XCTAssertEqual(answersAfter.map(\.1), answersBefore.map(\.1), "spending never rescores an answer")
    }
}
