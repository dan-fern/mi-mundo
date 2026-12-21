import Foundation
import SwiftData
import XCTest
@testable import MiMundo

/// Edge cases of a kid's points balance: whose answers count, what part
/// credit, retakes and hints award, and which redemptions are spent.
@MainActor
final class RewardsBalanceTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }

    override func setUp() async throws {
        family = try Family()
    }

    /// Records one answer for `profile` (the kid by default) in its own
    /// sitting number `number`. Points are what the scoring rules award:
    /// base × attempt share (1st full, 2nd ¾, 3rd ½, later 0) × credit.
    @discardableResult
    private func answer(_ base: Int, by profile: Profile? = nil, number: Int = 1,
                        creditPercent: Int? = nil, colourHint: Bool = false,
                        correct: Bool = true, finished: Bool = true) throws -> QuizAnswer {
        let who = profile ?? family.kid
        let quiz = family.fetchAll(QuizSet.self).first ?? family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: who, quiz: quiz, run: 1, day: 1, number: number,
                                  startedAt: TestSupport.morning, targets: [])
        if finished { attempt.finishedAt = TestSupport.lastMinute }
        context.insert(attempt)
        let answer = QuizAnswer(attempt: attempt, countryID: "FRA", kind: .flag,
                                chosen: correct ? "FRA" : "ESP", chosenCountryID: nil,
                                correctAnswer: "FRA", choices: [],
                                basePoints: base, multipleChoice: false,
                                creditPercent: creditPercent, colourHint: colourHint,
                                askedAt: nil, answeredAt: TestSupport.morning)
        context.insert(answer)
        try context.save()
        return answer
    }

    private func reward(_ name: String = "Ice cream", cost: Int) throws -> Reward {
        let reward = Reward(name: name, emoji: "🍦", cost: cost)
        context.insert(reward)
        try context.save()
        return reward
    }

    private func secondKid() throws -> Profile {
        let kid = Profile(name: "Sibling", emoji: "🐯", role: .child)
        context.insert(kid)
        try context.save()
        return kid
    }

    private func balance(of profile: Profile? = nil) -> PointsBalance {
        try! Rewards.balance(for: (profile ?? family.kid).id, in: context)
    }

    private func error(_ result: Result<Redemption, Rewards.RedeemError>) -> Rewards.RedeemError? {
        if case .failure(let error) = result { error } else { nil }
    }

    // MARK: - Whose points

    func testTwoKidsKeepSeparateBalancesAndOnesPurchaseLeavesTheOtherAlone() throws {
        let sibling = try secondKid()
        try answer(30)
        try answer(50, by: sibling)
        _ = try Rewards.redeem(try reward(cost: 20), by: family.kid, in: context).get()
        XCTAssertEqual(balance(), PointsBalance(earned: 30, spent: 20))
        XCTAssertEqual(balance(of: sibling), PointsBalance(earned: 50, spent: 0))
    }

    func testAKidWithNoPointsCantSpendAnotherKidsPoints() throws {
        let sibling = try secondKid()
        try answer(50, by: sibling)
        XCTAssertEqual(error(Rewards.redeem(try reward(cost: 10), by: family.kid, in: context)),
                       .notEnoughPoints)
        XCTAssertEqual(balance(of: sibling).available, 50)
    }

    func testAParentsAnswersToTheSameQuizNeverCountForTheKid() throws {
        try answer(10)
        try answer(40, by: family.parent)
        XCTAssertEqual(balance(), PointsBalance(earned: 10, spent: 0))
        XCTAssertEqual(balance(of: family.parent).earned, 40, "the answers are stored, just not spendable")
    }

    // MARK: - What answers award

    func testWrongAnswerEarnsNothing() throws {
        try answer(50, correct: false)
        XCTAssertEqual(balance().earned, 0)
    }

    func testPartCreditAnswersAddWhatTheyWereAwarded() throws {
        let mirror = try answer(100, creditPercent: 75)
        let colours = try answer(100, creditPercent: 50)
        XCTAssertEqual(mirror.pointsAwarded, 75)
        XCTAssertEqual(colours.pointsAwarded, 50)
        XCTAssertEqual(balance().earned, 125)
    }

    func testRetakesAddWhatEachSittingWasAwarded() throws {
        try answer(100, number: 1)
        try answer(100, number: 2)
        try answer(100, number: 3)
        try answer(100, number: 4)
        // 100 + 75 + 50, and the 4th sitting is just for fun.
        XCTAssertEqual(balance().earned, 225)
    }

    func testColourHintDeductionsAreInTheBalance() throws {
        let hinted = try answer(16, colourHint: true)
        let hintedMirror = try answer(16, creditPercent: 75, colourHint: true)
        XCTAssertEqual(hinted.pointsAwarded, 12)
        XCTAssertEqual(hintedMirror.pointsAwarded, 9)
        XCTAssertEqual(balance().earned, 21)
    }

    func testAnswersFromAnUnfinishedSittingAlreadyCount() throws {
        try answer(10, finished: true)
        try answer(20, number: 2, finished: false)
        // 10 + 15 (second sitting pays ¾ of 20)
        XCTAssertEqual(balance().earned, 25)
    }

    func testANegativeAwardInCorruptDataDoesNotReduceEarned() throws {
        try answer(30)
        let corrupt = try answer(10)
        corrupt.pointsAwarded = -50
        try context.save()
        XCTAssertEqual(balance().earned, 30)
    }

    // MARK: - Spending

    func testCancelledRedemptionsDontCountButWaitingAndGivenOnesDo() throws {
        try answer(100)
        let waiting = try Rewards.redeem(try reward("A", cost: 10), by: family.kid, in: context).get()
        let given = try Rewards.redeem(try reward("B", cost: 20), by: family.kid, in: context).get()
        let cancelled = try Rewards.redeem(try reward("C", cost: 30), by: family.kid, in: context).get()
        XCTAssertTrue(Rewards.markGiven(given, in: context))
        XCTAssertTrue(Rewards.cancel(cancelled, in: context))
        XCTAssertTrue(waiting.isWaiting)
        XCTAssertEqual(balance(), PointsBalance(earned: 100, spent: 30))
        XCTAssertEqual(balance().available, 70)
    }

    func testManyRedemptionsSumCorrectly() throws {
        try answer(100)
        let sweet = try reward(cost: 7)
        for _ in 0..<10 {
            _ = try Rewards.redeem(sweet, by: family.kid, in: context).get()
        }
        XCTAssertEqual(family.fetchAll(Redemption.self).count, 10)
        XCTAssertEqual(balance(), PointsBalance(earned: 100, spent: 70))
        XCTAssertEqual(balance().available, 30)
    }

    func testCostEqualToAvailableCanBeBoughtAgainAfterACancellation() throws {
        try answer(20)
        let ice = try reward(cost: 20)
        let first = try Rewards.redeem(ice, by: family.kid, in: context).get()
        XCTAssertEqual(error(Rewards.redeem(ice, by: family.kid, in: context)), .notEnoughPoints)
        XCTAssertTrue(Rewards.cancel(first, in: context))
        XCTAssertNoThrow(try Rewards.redeem(ice, by: family.kid, in: context).get())
        XCTAssertEqual(balance(), PointsBalance(earned: 20, spent: 20))
        XCTAssertEqual(balance().available, 0)
    }

    func testEarningMoreAfterGoingBelowZeroOnlyCountsTheSurplusOverWhatWasSpent() throws {
        let drawing = try answer(25)
        _ = try Rewards.redeem(try reward(cost: 25), by: family.kid, in: context).get()
        // A parent overturns the drawing down to 10 after the points were spent.
        drawing.pointsAwarded = 10
        try context.save()
        XCTAssertEqual(balance(), PointsBalance(earned: 10, spent: 25))
        XCTAssertEqual(balance().available, 0)
        // Today's code keeps the debt: earning 20 more leaves 30 - 25.
        try answer(20, number: 1)
        XCTAssertEqual(balance(), PointsBalance(earned: 30, spent: 25))
        XCTAssertEqual(balance().available, 5)
    }
}
