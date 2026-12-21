import Foundation
import SwiftData
import XCTest
@testable import MiMundo

/// A tiny deterministic generator (SplitMix64) so property loops replay
/// exactly from their seed.
private struct PropertyRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Property-style tests for the rewards shop: random inputs from fixed
/// seeds, checked against invariants and independent models. A failure
/// message names the seed (and step) so it can be replayed.
@MainActor
final class RewardsPropertyTests: XCTestCase {
    private enum State { case waiting, given, cancelled }
    private struct Bought { var cost: Int; var state: State }

    /// Each answer gets its own made-up country: an answer is unique per
    /// sitting, country and question, so reusing one would replace it.
    private func earn(_ points: Int, family: Family, quiz: QuizSet, attempt: QuizAttempt,
                      country: String = UUID().uuidString) {
        let answer = QuizAnswer(attempt: attempt, countryID: country, kind: .name, chosen: "France",
                                chosenCountryID: country, correctAnswer: "France", choices: [],
                                basePoints: max(points, 0), multipleChoice: false, askedAt: nil,
                                answeredAt: TestSupport.morning)
        // Set directly so the test controls exactly what was earned (even negatives).
        answer.pointsAwarded = points
        family.context.insert(answer)
    }

    private func makeAttempt(_ family: Family) -> (QuizSet, QuizAttempt) {
        let quiz = family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: family.kid, quiz: quiz, run: 1, day: 1, number: 1,
                                  startedAt: TestSupport.morning, targets: [])
        family.context.insert(attempt)
        return (quiz, attempt)
    }

    // MARK: - PointsBalance

    func testAvailableIsNeverNegativeAndIsEarnedLessSpentFloored() {
        for seed in UInt64(1)...5 {
            var rng = PropertyRNG(seed: seed)
            for i in 0..<300 {
                let earned = Int.random(in: 0...5_000, using: &rng)
                let spent = Int.random(in: 0...6_000, using: &rng)
                let balance = PointsBalance(earned: earned, spent: spent)
                let ctx = "seed \(seed) case \(i) earned \(earned) spent \(spent)"
                XCTAssertGreaterThanOrEqual(balance.available, 0, ctx)
                XCTAssertEqual(balance.available, max(earned - spent, 0), ctx)
                if earned >= spent { XCTAssertEqual(balance.available, earned - spent, ctx) }
                else { XCTAssertEqual(balance.available, 0, ctx) }
            }
        }
    }

    func testCanAffordIsExactlyOneThroughAvailable() {
        for seed in UInt64(10)...14 {
            var rng = PropertyRNG(seed: seed)
            for i in 0..<300 {
                let balance = PointsBalance(earned: Int.random(in: 0...200, using: &rng),
                                            spent: Int.random(in: 0...250, using: &rng))
                let cost = Int.random(in: -20...260, using: &rng)
                let ctx = "seed \(seed) case \(i) balance \(balance) cost \(cost)"
                XCTAssertEqual(balance.canAfford(cost), cost >= 1 && cost <= balance.available, ctx)
            }
            // Boundaries around the available amount.
            let edge = PointsBalance(earned: 50, spent: 20)
            XCTAssertTrue(edge.canAfford(30), "seed \(seed)")
            XCTAssertFalse(edge.canAfford(31), "seed \(seed)")
            XCTAssertFalse(edge.canAfford(0), "seed \(seed)")
        }
    }

    // MARK: - Balance from records

    func testBalanceEarnsOnlyNonNegativePointsAndSpendsOnlyUncancelled() throws {
        for seed in UInt64(20)...23 {
            var rng = PropertyRNG(seed: seed)
            let family = try Family()
            let (quiz, attempt) = makeAttempt(family)
            var expectedEarned = 0
            for _ in 0..<40 {
                let points = Int.random(in: -10...40, using: &rng)
                earn(points, family: family, quiz: quiz, attempt: attempt)
                expectedEarned += max(points, 0)
            }
            var expectedSpent = 0
            for _ in 0..<40 {
                let reward = Reward(name: "R", emoji: "🍦", cost: Int.random(in: 1...50, using: &rng))
                family.context.insert(reward)
                let redemption = Redemption(profileID: family.kid.id, reward: reward, redeemedAt: TestSupport.morning)
                if Bool.random(using: &rng) { redemption.cancelledAt = TestSupport.morning }
                else { expectedSpent += reward.cost
                    if Bool.random(using: &rng) { redemption.givenAt = TestSupport.morning } }
                family.context.insert(redemption)
            }
            try family.context.save()
            let balance = try! Rewards.balance(for: family.kid.id, in: family.context)
            XCTAssertEqual(balance, PointsBalance(earned: expectedEarned, spent: expectedSpent), "seed \(seed)")
            let direct = Rewards.balance(answers: family.fetchAll(QuizAnswer.self),
                                         redemptions: family.fetchAll(Redemption.self))
            XCTAssertEqual(direct, balance, "seed \(seed)")
        }
    }

    // MARK: - Random operation sequences

    func testRandomOperationsMatchAnIndependentModelAndNeverOverspend() throws {
        for seed in UInt64(100)...104 {
            var rng = PropertyRNG(seed: seed)
            let family = try Family()
            let (quiz, attempt) = makeAttempt(family)
            var shop: [Reward] = []
            for cost in [1, 3, 5, 8, 13, 21, 34, 55] {
                let reward = Reward(name: "R\(cost)", emoji: "🎁", cost: cost)
                family.context.insert(reward)
                shop.append(reward)
            }
            try family.context.save()

            var earned = 0
            var bought: [Bought] = []
            var records: [Redemption] = []

            func spent() -> Int { bought.reduce(0) { $0 + ($1.state == .cancelled ? 0 : $1.cost) } }

            for step in 0..<120 {
                let ctx = "seed \(seed) step \(step)"
                switch Int.random(in: 0..<100, using: &rng) {
                case 0..<30:
                    let points = Int.random(in: 1...40, using: &rng)
                    earn(points, family: family, quiz: quiz, attempt: attempt)
                    try family.context.save()
                    earned += points
                case 30..<70:
                    let reward = shop.randomElement(using: &rng)!
                    let affordable = reward.cost <= max(earned - spent(), 0)
                    let result = Rewards.redeem(reward, by: family.kid, in: family.context,
                                                now: TestSupport.morning(plusDays: step))
                    switch result {
                    case .success(let redemption):
                        XCTAssertTrue(affordable, "bought something unaffordable: \(ctx)")
                        bought.append(Bought(cost: reward.cost, state: .waiting))
                        records.append(redemption)
                        XCTAssertLessThanOrEqual(spent(), earned, "overspent at purchase: \(ctx)")
                    case .failure(let error):
                        XCTAssertFalse(affordable, "refused an affordable reward (\(error)): \(ctx)")
                        XCTAssertEqual(error, .notEnoughPoints, ctx)
                    }
                case 70..<85:
                    guard !records.isEmpty else { break }
                    let i = Int.random(in: 0..<records.count, using: &rng)
                    let ok = Rewards.markGiven(records[i], in: family.context)
                    XCTAssertEqual(ok, bought[i].state == .waiting, "give result: \(ctx)")
                    if ok { bought[i].state = .given }
                default:
                    guard !records.isEmpty else { break }
                    let i = Int.random(in: 0..<records.count, using: &rng)
                    let ok = Rewards.cancel(records[i], in: family.context)
                    XCTAssertEqual(ok, bought[i].state == .waiting, "cancel result: \(ctx)")
                    if ok { bought[i].state = .cancelled }
                }
                let balance = try! Rewards.balance(for: family.kid.id, in: family.context)
                XCTAssertEqual(balance, PointsBalance(earned: earned, spent: spent()), "balance vs model: \(ctx)")
                XCTAssertLessThanOrEqual(balance.spent, balance.earned, "spent > earned: \(ctx)")
                XCTAssertEqual(balance.available, earned - spent(), ctx)
            }
            XCTAssertEqual(family.fetchAll(Redemption.self).count, bought.count, "seed \(seed)")
        }
    }

    // MARK: - Give / cancel

    func testGiveAndCancelAreIdempotentAndMutuallyExclusive() throws {
        for seed in UInt64(200)...204 {
            var rng = PropertyRNG(seed: seed)
            let family = try Family()
            let (quiz, attempt) = makeAttempt(family)
            earn(1_000, family: family, quiz: quiz, attempt: attempt)
            let reward = Reward(name: "Ice cream", emoji: "🍦", cost: 7)
            family.context.insert(reward)
            try family.context.save()

            for round in 0..<20 {
                let ctx = "seed \(seed) round \(round)"
                let redemption = try Rewards.redeem(reward, by: family.kid, in: family.context).get()
                let spentBefore = try! Rewards.balance(for: family.kid.id, in: family.context).spent
                let ops = (0..<Int.random(in: 2...6, using: &rng)).map { _ in Bool.random(using: &rng) } // true = give
                let firstTime = TestSupport.morning(plusDays: round + 1)
                for (n, give) in ops.enumerated() {
                    let when = n == 0 ? firstTime : TestSupport.morning(plusDays: round + 100 + n)
                    let ok = give
                        ? Rewards.markGiven(redemption, in: family.context, now: when)
                        : Rewards.cancel(redemption, in: family.context, now: when)
                    XCTAssertEqual(ok, n == 0, "only the first op may succeed (op \(n), give \(give)): \(ctx)")
                }
                let firstWasGive = ops[0]
                XCTAssertEqual(redemption.givenAt != nil, firstWasGive, ctx)
                XCTAssertEqual(redemption.cancelledAt != nil, !firstWasGive, ctx)
                XCTAssertFalse(redemption.givenAt != nil && redemption.cancelledAt != nil, "both given and cancelled: \(ctx)")
                XCTAssertEqual(redemption.givenAt ?? redemption.cancelledAt, firstTime, "timestamp changed by a later op: \(ctx)")
                XCTAssertFalse(redemption.isWaiting, ctx)
                let spentAfter = try! Rewards.balance(for: family.kid.id, in: family.context).spent
                XCTAssertEqual(spentAfter, firstWasGive ? spentBefore : spentBefore - reward.cost, ctx)
            }
        }
    }

    // MARK: - validated

    func testValidatedAcceptsExactlyTrimmedNonEmptyNamesWithCostsInRange() {
        let whitespace = [" ", "  ", "\t", "\n", " \n\t "]
        let letters = ["a", "Z", "é", "7", "🍦", "x y", "Ice cream"]
        for seed in UInt64(300)...304 {
            var rng = PropertyRNG(seed: seed)
            for i in 0..<400 {
                let core = Bool.random(using: &rng) && i % 4 != 0
                    ? (0..<Int.random(in: 1...3, using: &rng)).map { _ in letters.randomElement(using: &rng)! }.joined()
                    : ""
                let lead = Bool.random(using: &rng) ? whitespace.randomElement(using: &rng)! : ""
                let trail = Bool.random(using: &rng) ? whitespace.randomElement(using: &rng)! : ""
                let name = core.isEmpty ? lead + trail : lead + core + trail
                let boundaries = [-1, 0, 1, 2, 9_999, 10_000, 10_001, Int.min / 2, Int.max / 2]
                let cost = i % 3 == 0 ? boundaries.randomElement(using: &rng)!
                                      : Int.random(in: -100...10_200, using: &rng)
                let ctx = "seed \(seed) case \(i) name \(name.debugDescription) cost \(cost)"

                let result = Rewards.validated(name: name, cost: cost)
                let shouldAccept = !core.isEmpty && (1...10_000).contains(cost)
                if shouldAccept {
                    XCTAssertNotNil(result, ctx)
                    XCTAssertEqual(result?.name, core, ctx)
                    XCTAssertEqual(result?.cost, cost, ctx)
                } else {
                    XCTAssertNil(result, ctx)
                }
            }
        }
        XCTAssertEqual(Reward.costRange, 1...10_000)
    }
}
