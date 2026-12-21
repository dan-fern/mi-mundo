import Foundation
import SwiftData
import XCTest
@testable import MiMundo

/// Which records go into a kid's balance: whose answers, which sittings,
/// which redemptions. The arithmetic is the Rust core's (`reward_balance`,
/// tested there); these check what the app fetches and hands it.
@MainActor
final class RewardsBalanceTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }

    override func setUp() async throws {
        family = try Family()
    }

    /// Records one right answer for `profile` (the kid by default) in its
    /// own sitting number `number` (2nd sitting pays ¾).
    private func answer(_ base: Int, by profile: Profile? = nil, number: Int = 1,
                        finished: Bool = true) throws {
        let who = profile ?? family.kid
        let quiz = family.fetchAll(QuizSet.self).first ?? family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: who, quiz: quiz, run: 1, day: 1, number: number,
                                  startedAt: TestSupport.morning, targets: [])
        if finished { attempt.finishedAt = TestSupport.lastMinute }
        context.insert(attempt)
        let answer = QuizAnswer(attempt: attempt, countryID: "FRA", kind: .flag,
                                chosen: "FRA", chosenCountryID: nil,
                                correctAnswer: "FRA", choices: [],
                                basePoints: base, multipleChoice: false,
                                askedAt: nil, answeredAt: TestSupport.morning)
        context.insert(answer)
        try context.save()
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

    /// Damaged data reaches the core as it is: a negative award counts as
    /// nothing, and a huge one doesn't wrap around.
    func testOddAwardsAreHandedToTheCoreUnchanged() throws {
        try answer(30)
        let answers = family.fetchAll(QuizAnswer.self)
        answers[0].pointsAwarded = -50
        try answer(20, number: 2) // the 2nd sitting pays ¾: 15
        try context.save()
        XCTAssertEqual(balance().earned, 15)
        answers[0].pointsAwarded = Int.max
        try context.save()
        XCTAssertEqual(balance().earned, Int.max, "saturates instead of overflowing")
        XCTAssertEqual(balance().available, Int.max)
    }

    func testAKidWithNoPointsCantSpendAnotherKidsPoints() throws {
        let sibling = try secondKid()
        try answer(50, by: sibling)
        XCTAssertEqual(error(Rewards.redeem(try reward(cost: 10), by: family.kid, in: context)),
                       .notEnoughPoints)
        XCTAssertEqual(balance(of: sibling).available, 50)
    }

    // MARK: - Which records count

    func testAnswersFromAnUnfinishedSittingAlreadyCount() throws {
        try answer(10, finished: true)
        try answer(20, number: 2, finished: false)
        // 10 + 15 (second sitting pays ¾ of 20)
        XCTAssertEqual(balance().earned, 25)
    }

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

}
