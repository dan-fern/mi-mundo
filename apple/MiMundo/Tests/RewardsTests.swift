import Foundation
import SwiftData
import XCTest
@testable import MiMundo

/// The rewards shop (requirements §3.5): balances, spending, handing out.
@MainActor
final class RewardsTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }

    override func setUp() async throws {
        family = try Family()
    }

    /// Records a right first-try answer worth `points` for `profile`.
    private func earn(_ points: Int, by profile: Profile? = nil, country: String = "FRA") throws {
        let who = profile ?? family.kid
        let quiz = family.fetchAll(QuizSet.self).first ?? family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: who, quiz: quiz, run: 1, day: 1, number: 1,
                                  startedAt: TestSupport.morning, targets: [])
        context.insert(attempt)
        context.insert(QuizAnswer(attempt: attempt, countryID: country, kind: .name, chosen: "France",
                                  chosenCountryID: country, correctAnswer: "France", choices: [],
                                  basePoints: points, multipleChoice: false, askedAt: nil,
                                  answeredAt: TestSupport.morning))
        try context.save()
    }

    private func reward(_ name: String = "Ice cream", cost: Int) throws -> Reward {
        let reward = Reward(name: name, emoji: "🍦", cost: cost)
        context.insert(reward)
        try context.save()
        return reward
    }

    private var balance: PointsBalance { try! Rewards.balance(for: family.kid.id, in: context) }

    // MARK: - Balance

    func testANewKidHasNothingToSpend() {
        XCTAssertEqual(balance, PointsBalance(earned: 0, spent: 0))
        XCTAssertFalse(balance.canAfford(1))
    }

    func testEarnedPointsAddUpAcrossQuizzes() throws {
        try earn(10)
        try earn(15, country: "ESP")
        XCTAssertEqual(balance.available, 25)
    }

    func testAParentsPointsAreNotTheKids() throws {
        try earn(40, by: family.parent)
        XCTAssertEqual(balance.earned, 0)
    }

    func testSpendingLowersTheBalanceAndUndoingGivesItBack() throws {
        try earn(30)
        let ice = try reward(cost: 20)
        let redemption = try Rewards.redeem(ice, by: family.kid, in: context).get()
        XCTAssertEqual(balance, PointsBalance(earned: 30, spent: 20))
        XCTAssertEqual(balance.available, 10)
        XCTAssertTrue(Rewards.cancel(redemption, in: context))
        XCTAssertEqual(balance.available, 30)
    }

    func testABalanceNeverShowsBelowZero() {
        XCTAssertEqual(PointsBalance(earned: 10, spent: 25).available, 0)
        XCTAssertFalse(PointsBalance(earned: 10, spent: 25).canAfford(1))
    }

    func testAnOverturnedDrawingAfterSpendingLeavesNoDebt() throws {
        try earn(20)
        _ = try Rewards.redeem(try reward(cost: 20), by: family.kid, in: context).get()
        // A parent marks the answer wrong afterwards: what it earned goes.
        family.fetchAll(QuizAnswer.self).first?.pointsAwarded = 0
        try context.save()
        XCTAssertEqual(balance.available, 0)
        XCTAssertEqual(Rewards.redeem(try reward("Cookie", cost: 1), by: family.kid, in: context).failure,
                       .notEnoughPoints)
    }

    // MARK: - Spending

    func testExactlyEnoughPointsIsEnough() throws {
        try earn(20)
        XCTAssertNoThrow(try Rewards.redeem(try reward(cost: 20), by: family.kid, in: context).get())
        XCTAssertEqual(balance.available, 0)
    }

    func testOnePointShortIsRefusedAndNothingIsRecorded() throws {
        try earn(19)
        XCTAssertEqual(Rewards.redeem(try reward(cost: 20), by: family.kid, in: context).failure, .notEnoughPoints)
        XCTAssertTrue(family.fetchAll(Redemption.self).isEmpty)
    }

    /// The second buy is checked against what's left after the first, not
    /// against the balance the shop opened with.
    func testASecondBuyIsCheckedAgainstWhatsLeft() throws {
        try earn(30)
        let ice = try reward(cost: 20)
        XCTAssertNoThrow(try Rewards.redeem(ice, by: family.kid, in: context).get())
        XCTAssertEqual(Rewards.redeem(ice, by: family.kid, in: context).failure, .notEnoughPoints)
        XCTAssertEqual(family.fetchAll(Redemption.self).count, 1)
    }

    func testParentsCantBuy() throws {
        try earn(50, by: family.parent)
        XCTAssertEqual(Rewards.redeem(try reward(cost: 10), by: family.parent, in: context).failure, .notAKid)
    }

    func testARemovedRewardCantBeBought() throws {
        try earn(50)
        let gone = try reward(cost: 10)
        gone.removedAt = .now
        XCTAssertEqual(Rewards.redeem(gone, by: family.kid, in: context).failure, .notInTheShop)
    }

    func testARedemptionKeepsWhatItCostWhenTheRewardChanges() throws {
        try earn(50)
        let ice = try reward(cost: 20)
        let redemption = try Rewards.redeem(ice, by: family.kid, in: context).get()
        ice.name = "Big ice cream"
        ice.cost = 45
        ice.removedAt = .now
        try context.save()
        XCTAssertEqual(redemption.rewardName, "Ice cream")
        XCTAssertEqual(redemption.cost, 20)
        XCTAssertEqual(balance.available, 30)
    }

    // MARK: - Handing out

    func testGivenThenCantBeUndone() throws {
        try earn(20)
        let redemption = try Rewards.redeem(try reward(cost: 20), by: family.kid, in: context).get()
        XCTAssertTrue(redemption.isWaiting)
        XCTAssertTrue(Rewards.markGiven(redemption, in: context, now: TestSupport.nextMorning))
        XCTAssertEqual(redemption.givenAt, TestSupport.nextMorning)
        XCTAssertFalse(redemption.isWaiting)
        XCTAssertFalse(Rewards.cancel(redemption, in: context), "a reward already handed over keeps its cost")
        XCTAssertEqual(balance.available, 0)
    }

    func testUndoneThenCantBeGiven() throws {
        try earn(20)
        let redemption = try Rewards.redeem(try reward(cost: 20), by: family.kid, in: context).get()
        XCTAssertTrue(Rewards.cancel(redemption, in: context))
        XCTAssertFalse(Rewards.markGiven(redemption, in: context))
        XCTAssertFalse(Rewards.cancel(redemption, in: context), "undoing twice doesn't refund twice")
        XCTAssertEqual(balance.available, 20)
    }

    func testMarkingGivenByMistakeCanBePutBackButKeepsThePointsSpent() throws {
        try earn(20)
        let redemption = try Rewards.redeem(try reward(cost: 20), by: family.kid, in: context).get()
        XCTAssertFalse(Rewards.markNotGiven(redemption, in: context), "not given yet")
        XCTAssertTrue(Rewards.markGiven(redemption, in: context))
        XCTAssertTrue(Rewards.markNotGiven(redemption, in: context))
        XCTAssertTrue(redemption.isWaiting)
        XCTAssertEqual(balance.available, 0)
        XCTAssertTrue(Rewards.cancel(redemption, in: context), "back on the list, so it can be undone again")
        XCTAssertEqual(balance.available, 20)
        XCTAssertFalse(Rewards.markNotGiven(redemption, in: context), "an undone one isn't given")
    }

    func testTheRealBalanceCanGoBelowZeroButTheKidSeesZero() {
        let owing = PointsBalance(earned: 10, spent: 25)
        XCTAssertEqual(owing.net, -15)
        XCTAssertEqual(owing.available, 0)
        XCTAssertEqual(PointsBalance(earned: 40, spent: 25).available, 15, "later points pay it back first")
    }

    // MARK: - Deleting a kid

    func testDeletingAKidForeverTakesTheirRedemptionsAndDrawingsButNotAnotherKids() throws {
        let other = Profile(name: "Sib", emoji: "🐸", role: .child)
        context.insert(other)
        try earn(30)
        try earn(30, by: other)
        let ice = try reward(cost: 10)
        _ = try Rewards.redeem(ice, by: family.kid, in: context).get()
        _ = try Rewards.redeem(ice, by: other, in: context).get()
        for who in [family.kid, other] {
            context.insert(FlagDrawing(answerID: UUID(), profileID: who.id, countryID: "FRA",
                                       content: .freehand(FlagSketch()), scorePercent: 50, autoCorrect: false,
                                       drawnAt: TestSupport.morning))
        }
        try context.save()

        XCTAssertTrue(Profiles.deleteForever(family.kid, in: context))

        XCTAssertEqual(family.fetchAll(Redemption.self).map(\.profileID), [other.id])
        XCTAssertEqual(family.fetchAll(FlagDrawing.self).map(\.profileID), [other.id])
        XCTAssertEqual(Set(family.fetchAll(QuizAnswer.self).map(\.profileID)), [other.id])
        XCTAssertEqual(try Rewards.balance(for: other.id, in: context).available, 20)
        XCTAssertEqual(family.fetchAll(Reward.self).count, 1, "the shop's rewards stay")
    }

    // MARK: - The parent's form

    func testRewardFormNeedsANameAndACostInRange() {
        XCTAssertNil(Rewards.validated(name: "   ", cost: 10))
        XCTAssertNil(Rewards.validated(name: "Ice cream", cost: 0))
        XCTAssertNil(Rewards.validated(name: "Ice cream", cost: Reward.costRange.upperBound + 1))
        XCTAssertEqual(Rewards.validated(name: "  Ice cream \n", cost: 1)?.name, "Ice cream")
        XCTAssertEqual(Rewards.validated(name: "Trip", cost: Reward.costRange.upperBound)?.cost,
                       Reward.costRange.upperBound)
        XCTAssertNotNil(Rewards.validated(name: String(repeating: "a", count: Reward.maxNameLength), cost: 5))
        XCTAssertNil(Rewards.validated(name: String(repeating: "a", count: Reward.maxNameLength + 1), cost: 5))
    }

    /// The cost as typed: the field is text, so Save never uses a stale
    /// number, and anything that isn't a plain number can't be saved.
    func testRewardFormReadsTheCostAsTyped() {
        XCTAssertEqual(Rewards.validated(name: "Ice cream", costText: "25")?.cost, 25)
        XCTAssertEqual(Rewards.validated(name: "Ice cream", costText: " 25 ")?.cost, 25)
        for bad in ["", " ", "12a", "-5", "+5", "1,000", "1.5", "٣", "0", "10001", "99999999999999999999"] {
            XCTAssertNil(Rewards.validated(name: "Ice cream", costText: bad), "\(bad) shouldn't save")
        }
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }
}
